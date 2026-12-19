defmodule FastCDCTest do
  use ExUnit.Case, async: true

  alias FastCDC.{Chunk, Error, Profile}

  @small [min_size: 64, avg_size: 256, max_size: 1024]

  defp data(n) do
    :rand.seed(:exsss, {1, 2, n})
    :rand.bytes(n)
  end

  defp code({:error, %Error{code: code}}), do: code

  test "profile/1 defaults and overrides" do
    assert {:ok,
            %Profile{
              algorithm: "fastcdc-v2020-rs/1",
              min_size: 16_384,
              avg_size: 65_536,
              max_size: 262_144,
              normalization: 1,
              seed: 0
            }} = FastCDC.profile()

    assert {:ok, %Profile{min_size: 64, seed: 18_446_744_073_709_551_615}} =
             FastCDC.profile(@small ++ [seed: 18_446_744_073_709_551_615])
  end

  test "profile/1 rejects bad options" do
    bad = [
      [min_size: 62],
      [min_size: 65],
      [min_size: 1_048_578],
      [avg_size: 254],
      [max_size: 16_777_218],
      [max_size: 1022],
      [min_size: 100.0],
      [normalization: 4],
      [seed: -1],
      [seed: 18_446_744_073_709_551_616],
      [hash: :sha256],
      [unknown: 1],
      [seed: 1, seed: 1],
      [min_size: 1024, avg_size: 512],
      [avg_size: 4096, max_size: 2048],
      :not_a_list,
      [1, 2],
      [{"seed", 1}]
    ]

    for opts <- bad, do: assert(code(FastCDC.profile(opts)) == :invalid_options, inspect(opts))
  end

  test "manual profiles are validated again" do
    assert code(FastCDC.chunk("a", profile: %Profile{algorithm: "other/1"})) == :invalid_profile
    assert code(FastCDC.chunk("a", profile: %Profile{min_size: 1})) == :invalid_profile
    assert code(FastCDC.chunk("a", profile: %{min_size: 64})) == :invalid_profile
    assert code(FastCDC.chunk("a", profile: %Profile{}, seed: 1)) == :invalid_options
  end

  test "empty, tiny and boundary inputs satisfy the invariants" do
    for n <- [0, 1, 63, 64, 65, 1023, 1024, 1025, 100_001],
        input <- [data(n), :binary.copy(<<0>>, n)] do
      assert {:ok, chunks} = FastCDC.chunk(input, @small ++ [return: :data])
      assert IO.iodata_to_binary(Enum.map(chunks, & &1.data)) == input
      assert Enum.map(chunks, & &1.length) |> Enum.sum() == n
      assert Enum.map(chunks, & &1.offset) == chunks |> Enum.map(& &1.length) |> offsets()
      assert Enum.all?(chunks, &(&1.length <= 1024 and &1.length > 0))
      assert chunks |> Enum.drop(-1) |> Enum.all?(&(&1.length >= 64))
      assert n == 0 == (chunks == [])
    end
  end

  defp offsets([]), do: []
  defp offsets(lengths), do: [0 | lengths |> Enum.scan(&+/2) |> Enum.drop(-1)]

  test "default chunk/2 returns metadata only" do
    assert {:ok, [%Chunk{data: nil, digest: nil, digest_algorithm: :none, length: 3, offset: 0}]} =
             FastCDC.chunk("abc")
  end

  test "digests, and hash or return mode never move cuts" do
    input = data(20_000)
    cuts = fn {:ok, chunks} -> Enum.map(chunks, &{&1.offset, &1.length, &1.fingerprint}) end
    plain = FastCDC.chunk(input, @small)

    for hash <- [:none, :sha256, :blake3], return <- [:metadata, :data] do
      assert cuts.(FastCDC.chunk(input, @small ++ [hash: hash, return: return])) == cuts.(plain)
    end

    {:ok, chunks} = FastCDC.chunk(input, @small ++ [hash: :sha256, return: :data])
    for c <- chunks, do: assert(c.digest == :crypto.hash(:sha256, c.data))

    assert {:ok, [%{digest_algorithm: :blake3, digest: digest}]} = FastCDC.chunk(<<0>>, hash: :blake3)

    assert Base.encode16(digest, case: :lower) ==
             "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213"
  end

  test "returned data does not retain the input" do
    {:ok, chunks} = FastCDC.chunk(data(100_000), @small ++ [return: :data])

    for c <- chunks, c.length > 64 do
      assert :binary.referenced_byte_size(c.data) == c.length
    end
  end

  test "limits and error precedence" do
    assert code(FastCDC.chunk(:x, unknown: 1)) == :invalid_options
    assert code(FastCDC.chunk(:x, max_input_bytes: 1)) == :invalid_input
    assert code(FastCDC.chunk(<<1::3>>)) == :invalid_input
    assert code(FastCDC.chunk("ab", max_input_bytes: 1)) == :input_too_large
    assert {:ok, [_]} = FastCDC.chunk("a", max_input_bytes: 1, max_chunks: 1)
    assert code(FastCDC.chunk(data(5000), @small ++ [max_chunks: 1])) == :result_limit_exceeded

    for opts <- [
          [max_input_bytes: 0],
          [max_input_bytes: 268_435_457],
          [max_chunks: 1_048_577],
          [hash: :md5],
          [return: :bytes],
          [read_size: 10],
          [max_fragment_bytes: 10]
        ] do
      assert code(FastCDC.chunk("a", opts)) == :invalid_options, inspect(opts)
    end
  end

  test "nil and false option keys are rejected as unknown" do
    for key <- [nil, false], opts <- [[{key, 1}], [{key, 1}, {:foo, 42}], [{:foo, 1}, {key, 1}]] do
      assert code(FastCDC.profile(opts)) == :invalid_options, inspect(opts)
      assert code(FastCDC.chunk("a", opts)) == :invalid_options, inspect(opts)
      assert %Error{code: :invalid_options} = assert_raise(Error, fn -> FastCDC.stream([], opts) end)
      assert %Error{code: :invalid_options} = assert_raise(Error, fn -> FastCDC.file_stream("x", opts) end)
    end
  end

  test "errors have readable messages and never carry input" do
    {:error, error} = FastCDC.chunk("secret", max_input_bytes: 1)
    assert Exception.message(error) =~ "input_too_large"
    refute inspect(error) =~ "secret"
  end
end
