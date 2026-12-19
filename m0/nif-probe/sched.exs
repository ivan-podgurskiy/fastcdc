# M0 spike measurement: mix run sched.exs
# NIF call duration, scheduler heartbeat under load, and killing a caller mid-cut.
import Bitwise

pct = fn samples, p ->
  sorted = Enum.sort(samples)
  Enum.at(sorted, min(length(sorted) - 1, floor(length(sorted) * p)))
end

stats = fn samples -> "p50 #{pct.(samples, 0.5)} p99 #{pct.(samples, 0.99)} max #{Enum.max(samples)} us" end

default = {16_384, 65_536, 262_144, 1, 0}
largest = {1 <<< 20, 4 <<< 20, 16 <<< 20, 1, 0}
cut = fn data, {min, avg, max, level, seed} -> M0Probe.cut(data, min, avg, max, level, seed, :none) end

IO.puts("schedulers #{System.schedulers_online()}, dirty cpu #{:erlang.system_info(:dirty_cpu_schedulers_online)}")

IO.puts("\n== call duration (includes dirty scheduler hop) ==")

for {label, profile} <- [default: default, default_seeded: put_elem(default, 4, 1), largest: largest, largest_seeded: put_elem(largest, 4, 1)],
    {kind, data} <- [random: :rand.bytes(elem(profile, 2)), zeros: :binary.copy(<<0>>, elem(profile, 2))] do
  samples = for _ <- 1..200, do: elem(:timer.tc(fn -> cut.(data, profile) end), 0)
  {_, length} = cut.(data, profile)
  IO.puts("#{label} #{kind} (cut at #{length}): #{stats.(samples)}")
end

# Heartbeat: how late a 1 ms timer wakes an ordinary process.
beat = fn duration_ms ->
  stop = System.monotonic_time(:millisecond) + duration_ms

  Stream.repeatedly(fn ->
    t = System.monotonic_time(:microsecond)
    receive do: (_ -> :ok), after: (1 -> :ok)
    System.monotonic_time(:microsecond) - t - 1000
  end)
  |> Enum.take_while(fn _ -> System.monotonic_time(:millisecond) < stop end)
end

IO.puts("\n== heartbeat lateness, 3 s per row ==")
IO.puts("idle: #{stats.(beat.(3000))}")

for {label, profile} <- [default: default, largest: largest], callers <- [1, 4, 16, 32] do
  data = :binary.copy(<<0>>, elem(profile, 2))
  loop = fn loop -> cut.(data, profile) && loop.(loop) end
  pids = for _ <- 1..callers, do: spawn(fn -> loop.(loop) end)
  samples = beat.(3000)
  refs = Enum.map(pids, fn pid -> Process.monitor(pid) end)
  Enum.each(pids, &Process.exit(&1, :kill))
  Enum.each(refs, fn ref -> receive do: ({:DOWN, ^ref, _, _, _} -> :ok) end)
  IO.puts("#{label}, #{callers} callers: #{stats.(samples)}")
end

IO.puts("\n== kill a caller inside the largest cut ==")
data = :binary.copy(<<0>>, 16 <<< 20)
full = elem(:timer.tc(fn -> cut.(data, largest) end), 0)

samples =
  for _ <- 1..50 do
    parent = self()
    {pid, ref} = spawn_monitor(fn -> send(parent, :calling) && cut.(data, largest) && Process.sleep(:infinity) end)
    receive do: (:calling -> :ok)
    Process.sleep(2)
    status = Process.info(pid, :current_function)
    {us, :ok} = :timer.tc(fn -> Process.exit(pid, :kill) && receive(do: ({:DOWN, ^ref, _, _, _} -> :ok)) end)
    {us, status == {:current_function, {M0Probe, :cut, 7}}}
  end

IO.puts("one call #{full} us; #{Enum.count(samples, &elem(&1, 1))}/50 killed inside the NIF; DOWN after #{stats.(Enum.map(samples, &elem(&1, 0)))}")
