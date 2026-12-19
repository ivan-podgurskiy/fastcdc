# mix run bench/scheduler.exs
# Latency of one-window calls, heartbeat lateness under 1/4/16/32 callers.
stats = fn samples ->
  sorted = Enum.sort(samples)
  at = fn p -> Enum.at(sorted, min(length(sorted) - 1, floor(length(sorted) * p))) end
  "p50 #{at.(0.5)} p95 #{at.(0.95)} p99 #{at.(0.99)} max #{List.last(sorted)} us"
end

beat = fn ->
  stop = System.monotonic_time(:millisecond) + 2000

  Stream.repeatedly(fn ->
    started = System.monotonic_time(:microsecond)
    Process.sleep(1)
    System.monotonic_time(:microsecond) - started - 1000
  end)
  |> Enum.take_while(fn _ -> System.monotonic_time(:millisecond) < stop end)
end

largest = [min_size: 1_048_576, avg_size: 4_194_304, max_size: 16_777_216]
IO.puts("idle heartbeat: #{stats.(beat.())}")

for {label, opts, size} <- [{"default", [], 262_144}, {"largest", largest, 16_777_216}],
    hash <- [:none, :sha256, :blake3] do
  data = :binary.copy(<<0>>, size)
  call = fn -> FastCDC.chunk(data, opts ++ [hash: hash]) end
  latency = for _ <- 1..100, do: elem(:timer.tc(call), 0)
  IO.puts("\n#{label} #{hash}, one window: #{stats.(latency)}")

  for callers <- [1, 4, 16, 32] do
    pids = for _ <- 1..callers, do: spawn(fn -> Stream.repeatedly(call) |> Stream.run() end)
    lateness = beat.()
    refs = Enum.map(pids, &Process.monitor/1)
    Enum.each(pids, &Process.exit(&1, :kill))
    for ref <- refs, do: receive(do: ({:DOWN, ^ref, _, _, _} -> :ok))
    IO.puts("  #{callers} callers, heartbeat: #{stats.(lateness)}")
  end
end
