defmodule FastCDC.ExampleTest do
  use ExUnit.Case
  import ExUnit.CaptureIO

  test "dedup manifest example runs and reuses chunks after an insert" do
    output = capture_io(fn -> Code.eval_file("examples/dedup_manifest.exs") end)
    assert [_, total, new] = Regex.run(~r/v2: (\d+) chunks, (\d+) new/, output)
    assert String.to_integer(new) <= 3 and String.to_integer(total) > 20
  end
end
