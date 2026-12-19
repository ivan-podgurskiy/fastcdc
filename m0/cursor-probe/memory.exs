# M0 spike measurement: elixir memory.exs
# Peak BEAM memory (sampled) while chunking with default sizes and a trivial max-size cut.
Code.require_file("cursor.exs", __DIR__)

import Bitwise

max = 256 * 1024
block = :binary.copy("x", max)

run = fn label, total, frag ->
  source = Stream.repeatedly(fn -> binary_part(block, 0, frag) end) |> Stream.take(div(total, frag))

  {us, {bytes, proc, bin}} =
    :timer.tc(fn ->
      source
      |> CursorProbe.stream(max_size: max, max_fragment_bytes: 1 <<< 20, cut: &{0, byte_size(&1)})
      |> Enum.reduce({0, 0, 0}, fn {_, d, _}, {n, p, b} ->
        {n + byte_size(d), max(p, elem(Process.info(self(), :memory), 1)), max(b, :erlang.memory(:binary))}
      end)
    end)

  ^bytes = div(total, frag) * frag
  IO.puts("#{label}: #{div(bytes, 1 <<< 20)} MiB, fragment #{frag} B, peak process #{div(proc, 1024)} KiB, peak binary #{div(bin, 1024)} KiB, #{div(us, 1000)} ms")
  :erlang.garbage_collect()
end

run.("64 KiB reads", 64 <<< 20, 64 * 1024)
run.("64 KiB reads", 1 <<< 30, 64 * 1024)
run.("1 B fragments", 4 <<< 20, 1)
run.("1 B fragments", 16 <<< 20, 1)
