Code.require_file("../../cursor-probe/cursor.exs", __DIR__)

# Fixtures come from the upstream Rust iterator, not from this wrapper:
#   cd ../oracle && cargo run --release --locked -- golden > ../../test/fixtures/golden-v2020.txt
# Needs no oracle binary at test time.
defmodule M0ProbeGoldenTest do
  use ExUnit.Case
  import Bitwise

  @fixture Path.join(__DIR__, "../../../test/fixtures/golden-v2020.txt")

  # Same xorshift64 as random_bytes in the oracle.
  defp input("random", n) do
    {bytes, _} =
      Enum.map_reduce(1..n//1, 0x9E3779B97F4A7C15, fn _, x ->
        x = bxor(x, x <<< 13 &&& 0xFFFF_FFFF_FFFF_FFFF)
        x = bxor(x, x >>> 7)
        x = bxor(x, x <<< 17 &&& 0xFFFF_FFFF_FFFF_FFFF)
        {x &&& 0xFF, x}
      end)

    :binary.list_to_bin(bytes)
  end

  defp input("zeros", n), do: :binary.copy(<<0>>, n)

  defp cases do
    @fixture
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.chunk_while(
      nil,
      fn
        "case " <> header, acc -> if acc, do: {:cont, acc, {header, []}}, else: {:cont, {header, []}}
        line, {header, lines} -> {:cont, {header, [line | lines]}}
      end,
      fn acc -> {:cont, acc, nil} end
    )
  end

  defp numbers(string), do: string |> String.split() |> Enum.map(&String.to_integer/1)

  test "cursor over the NIF reproduces the golden chunks" do
    cases = cases()
    assert length(cases) == 108

    for {header, lines} <- cases do
      [kind, rest] = String.split(header, " ", parts: 2)
      [n, min, avg, max, level, seed] = numbers(rest)
      cut = &M0Probe.cut(&1, min, avg, max, level, seed, :none)

      actual =
        [input(kind, n)]
        |> CursorProbe.stream(max_size: max, max_fragment_bytes: 16 <<< 20, cut: cut)
        |> Enum.map(fn {offset, data, {fingerprint, nil}} -> [offset, byte_size(data), fingerprint] end)

      assert actual == lines |> Enum.reverse() |> Enum.map(&numbers/1), header
    end
  end
end
