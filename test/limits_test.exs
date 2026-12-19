# Extreme profiles and concurrent load (AC-08). The heartbeat bound is deliberately loose for shared CI.
defmodule FastCDC.LimitsTest do
  use ExUnit.Case, async: false

  @smallest [min_size: 64, avg_size: 256, max_size: 1024, normalization: 3, seed: 1]
  @largest [min_size: 1_048_576, avg_size: 4_194_304, max_size: 16_777_216]

  test "extreme profiles reassemble the input bytes" do
    block = :binary.copy(<<0, 1, 2, 3, 4, 5, 6, 7>>, 1_048_576)
    data = block <> block <> block

    for opts <- [@smallest, @largest] do
      stream = FastCDC.stream([block, block, block], opts ++ [max_fragment_bytes: 16_777_216, return: :data])
      assert stream |> Enum.map(& &1.data) |> IO.iodata_to_binary() == data
    end
  end

  test "an ordinary process keeps running while many callers cut the largest windows" do
    data = :binary.copy(<<0>>, 16_777_216)

    pids =
      for _ <- 1..32 do
        spawn(fn -> Stream.repeatedly(fn -> FastCDC.chunk(data, @largest) end) |> Stream.run() end)
      end

    worst =
      Enum.max(
        for _ <- 1..200 do
          started = System.monotonic_time(:millisecond)
          Process.sleep(1)
          System.monotonic_time(:millisecond) - started
        end
      )

    refs = Enum.map(pids, &Process.monitor/1)
    Enum.each(pids, &Process.exit(&1, :kill))
    for ref <- refs, do: assert_receive({:DOWN, ^ref, _, _, _}, 5_000)
    assert worst < 250, "heartbeat was #{worst} ms late"
  end

  test "seeded and unseeded profiles give different boundaries" do
    :rand.seed(:exsss, {9, 9, 9})
    data = :rand.bytes(100_000)

    boundaries = fn seed ->
      {:ok, chunks} = FastCDC.chunk(data, Keyword.put(@smallest, :seed, seed))
      Enum.map(chunks, &{&1.offset, &1.length})
    end

    refute boundaries.(0) == boundaries.(1)
  end
end
