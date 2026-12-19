# M0 spike measurement: /usr/bin/time -l mix run rss.exs <MiB> <none|sha256|blake3>
# Streams <MiB> of random data through the cursor and the NIF, default sizes, chunks discarded.
Code.require_file("../cursor-probe/cursor.exs", __DIR__)
import Bitwise
[mib, hash] = System.argv()
hash = String.to_atom(hash)
mib = String.to_integer(mib)
:rand.seed(:exsss, {1, 2, 3})
block = :rand.bytes(8 * 1024 * 1024)
reads = Stream.map(0..(mib * 16 - 1)//1, &binary_part(block, rem(&1, 128) * 65_536, 65_536))

{us, {chunks, bytes}} =
  :timer.tc(fn ->
    reads
    |> CursorProbe.stream(max_size: 262_144, max_fragment_bytes: 1 <<< 20, cut: &M0Probe.cut(&1, 16_384, 65_536, 262_144, 1, 0, hash))
    |> Enum.reduce({0, 0}, fn {_, d, _}, {n, b} -> {n + 1, b + byte_size(d)} end)
  end)

true = bytes == mib * 1024 * 1024
IO.puts("#{hash} #{mib} MiB, #{chunks} chunks, #{div(us, 1000)} ms")
