# mix run scripts/fuzz.exs [SECONDS] [SEED]
# Runs in its own OS process, so a native fault shows up as a non-zero exit, not a lost test run.
{seconds, seed} =
  case Enum.map(System.argv(), &String.to_integer/1) do
    [seconds, seed] -> {seconds, seed}
    [seconds] -> {seconds, System.os_time()}
    [] -> {60, System.os_time()}
  end

IO.puts("fuzzing for #{seconds}s, seed #{seed}")
:rand.seed(:exsss, seed)

defmodule Fuzz do
  import Bitwise

  def pick(list), do: Enum.random(list)
  def int, do: pick([0, 1, 2, 3, 4, 63, 64, 255, 256, 257, 1023, 1024, 4096, :rand.uniform(1 <<< 25), 1 <<< 64, -1])
  def term,
    do: pick([int(), :rand.bytes(:rand.uniform(40)), <<1::3>>, nil, :none, :sha256, :data, 1.5, [], %{}, {1}])

  def data do
    size = pick([0, 1, :rand.uniform(2000), :rand.uniform(200_000)])
    pick([:rand.bytes(size), :binary.copy(<<:rand.uniform(256) - 1>>, size)])
  end

  def split("", _), do: []

  def split(data, limit) do
    n = min(byte_size(data), :rand.uniform(limit + 1) - 1)
    <<a::binary-size(^n), rest::binary>> = data
    [a | split(rest, limit)]
  end

  def native do
    args = [data(), pick([64, int()]), pick([256, int()]), pick([1024, int()]), pick([1, int()]), int(),
            pick([:none, :blake3, term()]), pick([true, false, term()])]

    args = if :rand.uniform(3) == 1, do: List.replace_at(args, :rand.uniform(8) - 1, term()), else: args

    try do
      case apply(FastCDC.Native, :cut_window, args) do
        {:ok, {length, _, _}} -> true = length > 0 and length <= byte_size(hd(args))
        {:error, reason} when is_atom(reason) -> true
      end
    rescue
      ArgumentError -> true
    end
  end

  def options do
    keys = ~w(min_size avg_size max_size normalization seed profile hash return max_input_bytes max_chunks x)a
    opts = for _ <- 1..:rand.uniform(4), do: {pick(keys), term()}

    case FastCDC.chunk(data(), pick([opts, term()])) do
      {:ok, _} -> true
      {:error, %FastCDC.Error{}} -> true
    end
  end

  def parity do
    [a, b, c] = Enum.sort(for _ <- 1..3, do: (511 + :rand.uniform(2000)) * 2)
    opts = [min_size: min(a, 1 <<< 20), avg_size: b, max_size: c, normalization: :rand.uniform(4) - 1,
            seed: pick([0, :rand.uniform(1 <<< 62)]), hash: pick([:none, :sha256, :blake3])]
    data = data()
    {:ok, eager} = FastCDC.chunk(data, opts ++ [return: :data])
    ^data = IO.iodata_to_binary(Enum.map(eager, & &1.data))
    ^eager = Enum.to_list(FastCDC.stream(split(data, :rand.uniform(5000)), opts))
  end
end

deadline = System.monotonic_time(:second) + seconds

count =
  Stream.repeatedly(fn ->
    for _ <- 1..50, do: Fuzz.native()
    for _ <- 1..20, do: Fuzz.options()
    Fuzz.parity()
  end)
  |> Stream.take_while(fn _ -> System.monotonic_time(:second) < deadline end)
  |> Enum.count()

IO.puts("ok: #{count} rounds (50 native, 20 option, 1 parity cases each)")
