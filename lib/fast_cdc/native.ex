defmodule FastCDC.Native do
  @moduledoc false

  version = Mix.Project.config()[:version]
  source_url = Mix.Project.config()[:source_url]

  # Pre-release versions are always built from source by RustlerPrecompiled.
  use RustlerPrecompiled,
    otp_app: :fastcdc,
    crate: "fastcdc_nif",
    version: version,
    base_url: "#{source_url}/releases/download/v#{version}",
    force_build: System.get_env("FASTCDC_BUILD") in ["1", "true"],
    nif_versions: ["2.15"],
    targets: ~w(
      aarch64-apple-darwin
      x86_64-apple-darwin
      aarch64-unknown-linux-gnu
      x86_64-unknown-linux-gnu
    )

  def cut_window(_window, _min, _avg, _max, _level, _seed, _hash, _eof),
    do: :erlang.nif_error(:nif_not_loaded)
end
