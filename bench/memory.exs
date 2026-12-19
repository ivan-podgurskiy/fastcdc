# /usr/bin/time -l mix run bench/memory.exs file <MiB> | ones <MiB> | parents <count>
# Peak BEAM memory, sampled per chunk, chunks discarded. RSS comes from /usr/bin/time.
[mode, n] = System.argv()
n = String.to_integer(n)

{source, expected, cleanup} =
  case mode do
    "file" ->
      path = Path.join(System.tmp_dir!(), "fastcdc-mem-#{System.unique_integer([:positive])}")
      :rand.seed(:exsss, {1, 2, 3})
      block = :rand.bytes(1_048_576)
      File.open!(path, [:write, :raw], fn file -> for _ <- 1..n, do: :ok = :file.write(file, block) end)
      {FastCDC.file_stream(path), n * 1_048_576, fn -> File.rm!(path) end}

    "ones" ->
      source = Stream.repeatedly(fn -> "x" end) |> Stream.take(n * 1_048_576)
      {FastCDC.stream(source), n * 1_048_576, fn -> :ok end}

    "parents" ->
      parents = Stream.repeatedly(fn -> binary_part(:binary.copy("z", 1_048_576), 0, 100) end)
      {FastCDC.stream(Stream.take(parents, n)), n * 100, fn -> :ok end}
  end

{micros, {bytes, process, binary}} =
  :timer.tc(fn ->
    Enum.reduce(source, {0, 0, 0}, fn chunk, {bytes, process, binary} ->
      {bytes + chunk.length, max(process, elem(Process.info(self(), :memory), 1)),
       max(binary, :erlang.memory(:binary))}
    end)
  end)

cleanup.()
^expected = bytes

IO.puts(
  "#{mode} #{n}: #{bytes} bytes, peak process #{div(process, 1024)} KiB, " <>
    "peak VM binary #{div(binary, 1024)} KiB, #{div(micros, 1000)} ms"
)
