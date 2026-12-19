# M0 spike: elixir cursor_test.exs
Code.require_file("cursor.exs", __DIR__)
ExUnit.start()

defmodule CursorProbeTest do
  use ExUnit.Case
  import Bitwise

  @min 8
  @max 64

  # Stand-in for the NIF: content-dependent cut of one window.
  defp cut(window), do: {:erlang.phash2(window), find(window, @min)}
  defp find(w, i) when i >= byte_size(w), do: byte_size(w)
  defp find(w, i), do: if(rem(:binary.at(w, i - 1), 17) == 0, do: i, else: find(w, i + 1))

  defp run(source, opts \\ []),
    do: CursorProbe.stream(source, Keyword.merge([max_size: @max, max_fragment_bytes: 1 <<< 20, cut: &cut/1], opts))

  defp reference(data, offset \\ 0)
  defp reference("", _), do: []

  defp reference(data, offset) do
    {fp, n} = cut(binary_part(data, 0, min(@max, byte_size(data))))
    <<chunk::binary-size(^n), rest::binary>> = data
    [{offset, chunk, fp} | reference(rest, offset + n)]
  end

  defp split("", _), do: []

  defp split(data, limit) do
    n = min(byte_size(data), :rand.uniform(limit + 1) - 1)
    <<a::binary-size(^n), rest::binary>> = data
    [a | split(rest, limit)]
  end

  # Resource source that reports open, each pull and close to the test process.
  defp tracked(fragments) do
    test = self()

    Stream.resource(
      fn ->
        send(test, :open)
        fragments
      end,
      fn
        [] -> {:halt, []}
        [:boom | _] -> raise ArgumentError, "upstream boom"
        [h | t] -> send(test, :pull) && {[h], t}
      end,
      fn _ -> send(test, :close) end
    )
  end

  defp count(msg, n \\ 0) do
    receive do
      ^msg -> count(msg, n + 1)
    after
      0 -> n
    end
  end

  test "any fragmentation gives the same chunks as eager" do
    :rand.seed(:exsss, {1, 2, 3})

    for size <- [0, 1, @min - 1, @min, @max - 1, @max, @max + 1, 2 * @max, 5000] do
      data = :rand.bytes(size)
      expected = reference(data)
      ones = for <<b <- data>>, do: <<b>>

      for parts <- [[data], ones, split(data, 3), split(data, 100), split(data, 700), ["", data, ""]] do
        assert Enum.to_list(run(parts)) == expected, "size #{size}"
      end
    end
  end

  test "non-final windows are exactly max_size" do
    test = self()
    spy = fn w -> send(test, {:window, byte_size(w)}) && cut(w) end
    data = :binary.copy(<<1>>, 1000)
    Enum.to_list(run(split(data, 5), cut: spy))
    sizes = Stream.repeatedly(fn -> receive(do: ({:window, n} -> n), after: (0 -> nil)) end) |> Enum.take_while(& &1)
    # all-ones input always cuts at max, so only the last window is short
    assert sizes == List.duplicate(@max, 15) ++ [40]
  end

  test "source that delivers its last element together with halt" do
    data = :binary.copy("abcdefgh", 100)
    assert Enum.to_list(run(Stream.take([data, data, "ignored"], 2))) == reference(data <> data)
  end

  test "each enumeration starts a fresh cursor" do
    stream = run(tracked([:binary.copy("x", 200)]))
    assert Enum.to_list(stream) == Enum.to_list(stream)
  end

  test "take 0 does not open the source" do
    assert Enum.take(run(tracked(["abc"])), 0) == []
    assert count(:open) == 0
  end

  test "early halt closes once, reads only the lookahead" do
    assert [_] = Enum.take(run(tracked(List.duplicate(:binary.copy("x", 16), 1000))), 1)
    assert count(:close) == 1
    assert count(:pull) == div(2 * @max, 16)
  end

  test "consumer exception closes once" do
    assert_raise RuntimeError, "consumer", fn ->
      tracked([:binary.copy("x", 500)]) |> run() |> Enum.each(fn _ -> raise "consumer" end)
    end

    assert count(:close) == 1
  end

  test "upstream exception is unchanged and cleanup runs once" do
    assert_raise ArgumentError, "upstream boom", fn ->
      Enum.to_list(run(tracked([:binary.copy("x", 500), :boom])))
    end

    assert count(:close) == 1
  end

  test "invalid and oversized fragments raise and close once" do
    for {bad, reason} <- [{:atom, :invalid_fragment}, {["io"], :invalid_fragment}, {<<1::3>>, :invalid_fragment}, {"12345", :fragment_too_large}] do
      error = assert_raise CursorProbe.Error, fn -> Enum.to_list(run(tracked(["ab", bad, "cd"]), max_fragment_bytes: 4)) end
      assert error.code == reason
      assert count(:close) == 1
    end
  end

  test "invalid cut result raises and closes once" do
    for n <- [0, @max + 1] do
      assert_raise CursorProbe.Error, fn ->
        Enum.to_list(run(tracked([:binary.copy("x", 500)]), cut: fn _ -> {0, n} end))
      end

      assert count(:close) == 1
    end
  end

  test "emitted data does not retain the buffer" do
    # heap binaries (<= 64 B) own their bytes and misreport referenced size on OTP 27
    for {_, data, _} <- run([:binary.copy("y", 10_000)], max_size: 256), byte_size(data) > 64 do
      assert :binary.referenced_byte_size(data) == byte_size(data)
    end
  end

  test "small subbinaries do not retain their large parents" do
    :erlang.garbage_collect()
    before = :erlang.memory(:binary)
    test = self()

    parents =
      Stream.map(1..200, fn _ -> binary_part(:binary.copy("z", 1 <<< 20), 0, 100) end)

    probe =
      Stream.resource(
        fn -> nil end,
        fn _ ->
          :erlang.garbage_collect()
          send(test, {:grown, :erlang.memory(:binary) - before})
          {:halt, nil}
        end,
        fn _ -> :ok end
      )

    Enum.to_list(run(Stream.concat(parents, probe), max_size: 64 * 1024))
    assert_received {:grown, grown}
    assert grown < 20 <<< 20, "retained #{grown} bytes"
  end
end
