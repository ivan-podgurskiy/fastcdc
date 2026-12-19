Code.require_file("../../cursor-probe/cursor.exs", __DIR__)

# The parity test runs only with ORACLE=<path to the built fastcdc-m0-oracle binary>.
defmodule M0ProbeParityTest do
  use ExUnit.Case

  @oracle System.get_env("ORACLE")
  @profiles [
    {64, 256, 1024, 0, 0},
    {64, 256, 1024, 1, 18_446_744_073_709_551_615},
    {1000, 3000, 8192, 2, 1},
    {1024, 1024, 1024, 3, 7},
    {16_384, 65_536, 262_144, 1, 0},
    {16_384, 65_536, 262_144, 1, 1}
  ]

  setup_all do
    dir = Path.join(System.tmp_dir!(), "m0-parity-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    :rand.seed(:exsss, {4, 5, 6})

    files =
      for {name, data} <- [
            empty: "",
            tiny: "a",
            random: :rand.bytes(3 * 1024 * 1024 + 1),
            zeros: :binary.copy(<<0>>, 1_000_003)
          ] do
        path = Path.join(dir, Atom.to_string(name))
        File.write!(path, data)
        path
      end

    %{files: files}
  end

  defp cursor(source, {min, avg, max, level, seed}) do
    CursorProbe.stream(source,
      max_size: max,
      max_fragment_bytes: 1024 * 1024,
      cut: &M0Probe.cut(&1, min, avg, max, level, seed, :none)
    )
  end

  defp oracle(path, profile) do
    {out, 0} = System.cmd(@oracle, [path | Enum.map(Tuple.to_list(profile), &Integer.to_string/1)])

    for line <- String.split(out, "\n", trim: true) do
      line |> String.split() |> Enum.map(&String.to_integer/1) |> List.to_tuple()
    end
  end

  if !@oracle, do: @tag(skip: "ORACLE not set")

  test "cursor over the NIF matches the Rust iterator", %{files: files} do
    for path <- files, profile <- @profiles, read <- [977, 65_536] do
      chunks = path |> File.stream!(read) |> cursor(profile) |> Enum.to_list()

      assert Enum.map(chunks, fn {o, d, fp} -> {o, byte_size(d), elem(fp, 0)} end) == oracle(path, profile),
             "#{path} #{inspect(profile)} read #{read}"

      assert IO.iodata_to_binary(Enum.map(chunks, &elem(&1, 1))) == File.read!(path)
    end
  end

  test "NIF rejects invalid parameters instead of using them" do
    ok = [:binary.copy("x", 1024), 64, 256, 1024, 1, 0, :none]
    assert {_, _} = apply(M0Probe, :cut, ok)

    for {index, bad} <- [
          {0, ""}, {0, :binary.copy("x", 1025)}, {1, 62}, {1, 65}, {1, 512},
          {2, 254}, {2, 4_194_306}, {3, 1022}, {3, 16_777_218}, {4, 4}, {5, -1}
        ] do
      assert_raise ArgumentError, fn -> apply(M0Probe, :cut, List.replace_at(ok, index, bad)) end
    end
  end

  test "File.stream! handle is closed after an early halt", %{files: files} do
    path = Enum.find(files, &String.ends_with?(&1, "random"))
    open? = fn -> elem(System.cmd("lsof", ["-p", System.pid()]), 0) =~ Path.basename(Path.dirname(path)) end

    stream = path |> File.stream!(4096) |> cursor(hd(@profiles))
    assert Enum.reduce_while(stream, nil, fn _, _ -> {:halt, open?.()} end), "lsof did not see the open file"
    refute open?.()
  end
end
