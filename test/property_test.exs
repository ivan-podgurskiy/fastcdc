defmodule FastCDC.PropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  defp even(range), do: map(integer(range), &(&1 * 2))

  defp profile_opts do
    gen all(
          sizes <- tuple({even(32..512), even(128..2048), even(512..4096)}),
          level <- integer(0..3),
          seed <- one_of([constant(0), integer(0..18_446_744_073_709_551_615)])
        ) do
      {a, b, c} = sizes
      [min, avg, max] = Enum.sort([a, b, c])
      [min_size: min, avg_size: max(avg, 256), max_size: max(max, 1024), normalization: level, seed: seed]
    end
  end

  defp input do
    one_of([
      binary(max_length: 20_000),
      map(tuple({binary(min_length: 1, max_length: 8), integer(0..4000)}), fn {unit, n} ->
        :binary.copy(unit, n)
      end)
    ])
  end

  property "streamed fragments equal eager chunks and reassemble the input" do
    check all(
            data <- input(),
            opts <- profile_opts(),
            cuts <- list_of(integer(0..3000), max_length: 20),
            max_runs: 150
          ) do
      {:ok, eager} = FastCDC.chunk(data, opts ++ [return: :data, hash: :blake3])
      {fragments, rest} = Enum.map_reduce(cuts, data, &split_at(&2, &1))

      assert Enum.to_list(FastCDC.stream(fragments ++ [rest], opts ++ [hash: :blake3])) == eager
      assert IO.iodata_to_binary(Enum.map(eager, & &1.data)) == data
      assert eager |> Enum.drop(-1) |> Enum.all?(&(&1.length >= opts[:min_size]))
      assert Enum.all?(eager, &(&1.length <= opts[:max_size]))
    end
  end

  defp split_at(data, n) do
    n = min(n, byte_size(data))
    <<a::binary-size(^n), rest::binary>> = data
    {a, rest}
  end

  property "arbitrary options and inputs only produce tagged results" do
    junk = one_of([term(), integer(), binary(max_length: 40), atom(:alphanumeric)])

    key =
      member_of(
        ~w(min_size avg_size max_size normalization seed profile hash return max_input_bytes max_chunks bogus)a
      )

    check all(input <- junk, opts <- one_of([junk, list_of(tuple({key, junk}), max_length: 4)])) do
      for result <- [FastCDC.chunk(input, opts), FastCDC.profile(opts)] do
        assert match?({:ok, _}, result) or match?({:error, %FastCDC.Error{}}, result)
      end
    end
  end
end
