defmodule FastCDC.StreamTest do
  use ExUnit.Case, async: true

  alias FastCDC.Error

  @small [min_size: 64, avg_size: 256, max_size: 1024]

  defp data(n) do
    :rand.seed(:exsss, {3, 4, n})
    :rand.bytes(n)
  end

  defp split("", _), do: []

  defp split(data, limit) do
    n = min(byte_size(data), :rand.uniform(limit + 1) - 1)
    <<a::binary-size(^n), rest::binary>> = data
    [a | split(rest, limit)]
  end

  # Resource source that reports open, each pull and close to the test process.
  defp tracked(fragments) do
    test = self()

    Stream.resource(
      fn ->
        send(test, :open)
        fragments
      end,
      fn
        [] -> {:halt, []}
        [:boom | _] -> raise ArgumentError, "upstream boom"
        [h | t] -> send(test, :pull) && {[h], t}
      end,
      fn _ -> send(test, :close) end
    )
  end

  defp count(message, n \\ 0) do
    receive do
      ^message -> count(message, n + 1)
    after
      0 -> n
    end
  end

  defp run(source, opts \\ []), do: FastCDC.stream(source, @small ++ opts)

  test "any fragmentation gives the eager result" do
    for n <- [0, 1, 63, 64, 1023, 1024, 1025, 2048, 30_000], hash <- [:none, :sha256] do
      input = data(n)
      {:ok, expected} = FastCDC.chunk(input, @small ++ [hash: hash, return: :data])
      ones = for <<byte <- input>>, do: <<byte>>

      for parts <- [[input], ones, split(input, 3), split(input, 500), split(input, 5000), ["", input, ""]] do
        assert Enum.to_list(run(parts, hash: hash)) == expected
      end
    end
  end

  test "stream defaults to data, metadata on request" do
    assert [%{data: "abc"}] = Enum.to_list(run(["abc"]))
    assert [%{data: nil, length: 3}] = Enum.to_list(run(["abc"], return: :metadata))
  end

  test "source that delivers its last element together with halt" do
    input = data(800)
    assert run(Stream.take([input, input, "ignored"], 2)) |> Enum.map_join(& &1.data) == input <> input
  end

  test "options are validated when stream/2 is called" do
    for opts <- [[unknown: 1], [max_chunks: 1], [max_fragment_bytes: 0], [max_fragment_bytes: 16_777_217]] do
      assert_raise Error, fn -> FastCDC.stream(["a"], opts) end
    end
  end

  test "a non-enumerable source fails on enumeration with the protocol error" do
    stream = FastCDC.stream(:nope)
    assert_raise Protocol.UndefinedError, fn -> Enum.to_list(stream) end
  end

  test "each enumeration starts a fresh cursor" do
    stream = run(tracked([data(3000)]))
    assert Enum.to_list(stream) == Enum.to_list(stream)
  end

  test "take 0 does not open the source" do
    assert Enum.take(run(tracked(["abc"])), 0) == []
    assert count(:open) == 0
  end

  test "early halt closes once and reads only the lookahead" do
    assert [_] = Enum.take(run(tracked(List.duplicate(data(256), 1000))), 1)
    assert count(:close) == 1
    assert count(:pull) == 8
  end

  test "consumer exception closes once" do
    assert_raise RuntimeError, "consumer", fn ->
      tracked([data(5000)]) |> run() |> Enum.each(fn _ -> raise "consumer" end)
    end

    assert count(:close) == 1
  end

  test "upstream exception is unchanged and cleanup runs once" do
    assert_raise ArgumentError, "upstream boom", fn ->
      Enum.to_list(run(tracked([data(5000), :boom])))
    end

    assert count(:close) == 1
  end

  test "invalid and oversized fragments raise and close once" do
    for {bad, code} <- [
          {:atom, :invalid_fragment},
          {["io"], :invalid_fragment},
          {<<1::3>>, :invalid_fragment},
          {"12345", :fragment_too_large}
        ] do
      error =
        assert_raise Error, fn ->
          Enum.to_list(run(tracked(["ab", bad, "cd"]), max_fragment_bytes: 4))
        end

      assert error.code == code
      assert count(:close) == 1
    end
  end

  test "small subbinaries do not retain their large parents" do
    :erlang.garbage_collect()
    before = :erlang.memory(:binary)
    test = self()
    parents = Stream.map(1..200, fn _ -> binary_part(:binary.copy("z", 1_048_576), 0, 100) end)

    probe =
      Stream.resource(
        fn -> nil end,
        fn _ ->
          :erlang.garbage_collect()
          send(test, {:grown, :erlang.memory(:binary) - before})
          {:halt, nil}
        end,
        fn _ -> :ok end
      )

    Stream.concat(parents, probe) |> FastCDC.stream(max_size: 65_536, avg_size: 65_536) |> Stream.run()
    assert_received {:grown, grown}
    # other async tests also allocate binaries
    assert grown < 100_000_000, "retained #{grown} bytes"
  end

  @tag :tmp_dir
  test "file_stream matches eager and closes after halt", %{tmp_dir: dir} do
    path = Path.join(dir, "input.bin")
    input = data(100_000)
    File.write!(path, input)
    {:ok, expected} = FastCDC.chunk(input, @small ++ [return: :data])

    assert Enum.to_list(FastCDC.file_stream(path, @small)) == expected
    assert Enum.to_list(FastCDC.file_stream(path, @small ++ [read_size: 7])) == expected
    assert Enum.take(FastCDC.file_stream(path, @small), 1) == Enum.take(expected, 1)
  end

  @tag :tmp_dir
  test "early halt releases the file descriptor", %{tmp_dir: dir} do
    if File.dir?("/dev/fd") do
      path = Path.join(dir, "input.bin")
      File.write!(path, data(100_000))
      open_fds = fn -> length(File.ls!("/dev/fd")) end

      before = open_fds.()
      for _ <- 1..300, do: Enum.take(FastCDC.file_stream(path, @small), 1)
      assert open_fds.() - before < 5
    end
  end

  test "file_stream validates options first and keeps File semantics" do
    assert_raise Error, fn -> FastCDC.file_stream(123, unknown: 1) end

    for opts <- [[max_fragment_bytes: 1024], [read_size: 2_000_000], [read_size: 0]] do
      error = assert_raise Error, fn -> FastCDC.file_stream("x", opts) end
      assert error.code == :invalid_options
    end

    assert is_function(FastCDC.file_stream("x", max_fragment_bytes: 1024, read_size: 1024))
    assert_raise File.Error, fn -> Enum.to_list(FastCDC.file_stream("/nonexistent/x")) end
  end
end
