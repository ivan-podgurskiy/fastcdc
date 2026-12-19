# mix run bench/chunking.exs
# ORACLE=<path to the m0/oracle release binary> adds a direct Rust baseline.
:rand.seed(:exsss, {1, 2, 3})
mib = 1_048_576
inputs = %{"1 KiB" => :rand.bytes(1024), "1 MiB" => :rand.bytes(mib), "64 MiB" => :rand.bytes(64 * mib)}

fixed = fn data, size ->
  for offset <- 0..(byte_size(data) - 1)//size do
    :crypto.hash(:sha256, binary_part(data, offset, min(size, byte_size(data) - offset)))
  end
end

{:ok, sample} = FastCDC.chunk(inputs["64 MiB"])
mean = div(64 * mib, length(sample))
forced = Enum.count(sample, &(&1.length == 262_144))
IO.puts("default profile on 64 MiB random: #{length(sample)} chunks, mean #{mean} B, #{forced} forced at max")

Benchee.run(
  %{
    "cdc boundaries" => fn data -> {:ok, _} = FastCDC.chunk(data) end,
    "cdc sha256" => fn data -> {:ok, _} = FastCDC.chunk(data, hash: :sha256) end,
    "cdc blake3" => fn data -> {:ok, _} = FastCDC.chunk(data, hash: :blake3) end,
    "cdc stream of 256 KiB fragments, data" => fn data ->
      0..(byte_size(data) - 1)//262_144
      |> Stream.map(&binary_part(data, &1, min(262_144, byte_size(data) - &1)))
      |> FastCDC.stream()
      |> Stream.run()
    end,
    "fixed #{div(mean, 1024)} KiB sha256 (:crypto)" => fn data -> fixed.(data, mean) end
  },
  inputs: Map.new(inputs, fn {name, data} -> {name, data} end),
  before_scenario: fn data -> data end,
  warmup: 0.3,
  time: 1.5,
  percentiles: [50, 95, 99],
  print: [configuration: false]
)

if oracle = System.get_env("ORACLE") do
  path = Path.join(System.tmp_dir!(), "fastcdc-bench-#{System.unique_integer([:positive])}")
  File.write!(path, inputs["64 MiB"])
  {out, 0} = System.cmd(oracle, ["bench", path])
  File.rm!(path)
  IO.puts("direct Rust iterator, 64 MiB, boundaries only: #{String.trim(out)} MiB/s (median of 9)")
end

# Reuse after one edit: share of the new version's bytes already stored.
base = :rand.bytes(16 * mib)
<<a::binary-size(5_000_000), b::binary-size(1000), c::binary>> = base

edits = [
  insert: [a, "inserted", b, c],
  delete: [a, c],
  replace: [a, :rand.bytes(1000), c],
  append: [base, :rand.bytes(1000)]
]

cdc = fn data ->
  {:ok, chunks} = FastCDC.chunk(data, hash: :sha256)
  Enum.map(chunks, &{&1.digest, &1.length})
end

fixed_keys = fn data ->
  for offset <- 0..(byte_size(data) - 1)//mean do
    length = min(mean, byte_size(data) - offset)
    {:crypto.hash(:sha256, binary_part(data, offset, length)), length}
  end
end

IO.puts("\nreused bytes after one edit at offset 5 000 000 of 16 MiB")

for {name, edited} <- edits do
  edited = IO.iodata_to_binary(edited)

  [with_cdc, with_fixed] =
    for keys <- [cdc, fixed_keys] do
      stored = MapSet.new(keys.(base))

      reused =
        for {_, length} = key <- keys.(edited), MapSet.member?(stored, key), reduce: 0, do: (n -> n + length)

      Float.round(100 * reused / byte_size(edited), 1)
    end

  IO.puts("#{name}: cdc #{with_cdc}%, fixed #{with_fixed}%")
end

IO.puts("\nseed cost, 16 MiB, ms (median of 5)")

for {label, sizes} <- [small: [min_size: 64, avg_size: 256, max_size: 1024], default: []], seed <- [0, 1] do
  times =
    for _ <- 1..5,
        do: elem(:timer.tc(fn -> FastCDC.chunk(base, sizes ++ [seed: seed, max_chunks: 1_048_576]) end), 0)

  IO.puts("#{label} profile, seed #{seed}: #{div(Enum.at(Enum.sort(times), 2), 1000)}")
end
