# Fixtures come from the upstream Rust iterator, not from this library:
#   cd m0/oracle && cargo run --release --locked -- golden > ../../test/fixtures/golden-v2020.txt
defmodule FastCDC.GoldenTest do
  use ExUnit.Case, async: true
  import Bitwise

  @fixture Path.join(__DIR__, "fixtures/golden-v2020.txt")
  @external_resource @fixture

  # Same xorshift64 as random_bytes in the oracle.
  defp input("random", n) do
    1..n//1
    |> Enum.map_reduce(0x9E3779B97F4A7C15, fn _, x ->
      x = bxor(x, x <<< 13 &&& 0xFFFF_FFFF_FFFF_FFFF)
      x = bxor(x, x >>> 7)
      x = bxor(x, x <<< 17 &&& 0xFFFF_FFFF_FFFF_FFFF)
      {x &&& 0xFF, x}
    end)
    |> elem(0)
    |> :binary.list_to_bin()
  end

  defp input("zeros", n), do: :binary.copy(<<0>>, n)

  defp numbers(string), do: string |> String.split() |> Enum.map(&String.to_integer/1)

  test "eager and streamed chunking reproduce the golden chunks" do
    [_comments | cases] = @fixture |> File.read!() |> String.split("case ")
    assert length(cases) == 108

    for block <- cases do
      [header | lines] = String.split(block, "\n", trim: true)
      [kind, rest] = String.split(header, " ", parts: 2)
      [n, min, avg, max, level, seed] = numbers(rest)
      expected = Enum.map(lines, &numbers/1)
      input = input(kind, n)
      opts = [min_size: min, avg_size: avg, max_size: max, normalization: level, seed: seed]
      triple = &[&1.offset, &1.length, &1.fingerprint]

      {:ok, chunks} = FastCDC.chunk(input, opts)
      assert Enum.map(chunks, triple) == expected, header

      streamed = [input] |> FastCDC.stream(opts ++ [max_fragment_bytes: 16_777_216])
      assert Enum.map(streamed, triple) == expected, header
    end
  end
end
