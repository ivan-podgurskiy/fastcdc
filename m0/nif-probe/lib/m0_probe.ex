defmodule M0Probe do
  use Rustler, otp_app: :m0_probe, crate: "m0_probe", mode: :release
  def cut(_window, _min, _avg, _max, _level, _seed, _hash), do: :erlang.nif_error(:nif_not_loaded)
end
