# FastCDC.Native is not public API, but it is callable, so it validates on its own.
defmodule FastCDC.NativeSafetyTest do
  use ExUnit.Case, async: true

  @ok [:binary.copy("x", 1024), 64, 256, 1024, 1, 0, :none, false]

  defp call(args), do: apply(FastCDC.Native, :cut_window, args)

  test "valid window" do
    assert {:ok, {length, _fingerprint, nil}} = call(@ok)
    assert length in 64..1024
  end

  test "bad values return tagged errors" do
    for {index, bad} <- [
          {0, ""},
          {0, :binary.copy("x", 1023)},
          {0, :binary.copy("x", 1025)},
          {1, 62},
          {1, 65},
          {1, 512},
          {2, 254},
          {2, 4_194_306},
          {3, 1022},
          {3, 16_777_218},
          {4, 4},
          {4, 256},
          {4, 257},
          {6, :md5}
        ] do
      assert {:error, reason} = call(List.replace_at(@ok, index, bad)), "#{index}: #{inspect(bad, limit: 3)}"
      assert reason in [:invalid_profile, :invalid_window]
    end
  end

  test "wrong types raise ArgumentError" do
    for {index, bad} <- [{0, <<1::3>>}, {0, 1}, {1, -1}, {5, -1}, {6, "none"}, {7, nil}] do
      assert_raise ArgumentError, fn -> call(List.replace_at(@ok, index, bad)) end
    end
  end

  test "concurrent callers get identical results" do
    data = :binary.copy("abcdefgh", 100_000)
    expected = FastCDC.chunk(data, hash: :sha256)

    1..64
    |> Task.async_stream(fn _ -> FastCDC.chunk(data, hash: :sha256) end, max_concurrency: 32)
    |> Enum.each(&assert &1 == {:ok, expected})
  end
end
