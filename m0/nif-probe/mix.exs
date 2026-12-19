defmodule M0Probe.MixProject do
  use Mix.Project
  def project do
    [app: :m0_probe, version: "0.0.0", elixir: "~> 1.18", deps: [
      {:jason, path: "/Users/ivanpodgurskiy/Projects/personal/research/simdutf-nif/work/nif_probe/deps/jason", override: true},
      {:rustler, path: "/Users/ivanpodgurskiy/Projects/personal/research/simdutf-nif/work/nif_probe/deps/rustler", runtime: false}
    ]]
  end
end
