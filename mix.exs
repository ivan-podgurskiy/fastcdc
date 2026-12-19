defmodule FastCDC.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/ivan-podgurskiy/fastcdc"

  def project do
    [
      app: :fastcdc,
      version: @version,
      elixir: "~> 1.16",
      deps: deps(),
      name: "FastCDC",
      description: "Content-defined chunking (FastCDC v2020) for binaries, streams and files.",
      source_url: @source_url,
      package: package(),
      docs: [
        main: "readme",
        source_ref: "v#{@version}",
        extras:
          ~w(README.md CHANGELOG.md SECURITY.md CONTRIBUTING.md LICENSE THIRD_PARTY_NOTICES.md) ++
            [{"bench/README.md", filename: "benchmarks", title: "Benchmarks"}]
      ]
    ]
  end

  def application, do: [extra_applications: [:logger]]

  defp deps do
    [
      {:rustler_precompiled, "~> 0.8"},
      {:rustler, "~> 0.38.0", optional: true},
      {:stream_data, "~> 1.0", only: [:dev, :test]},
      {:benchee, "~> 1.3", only: :dev},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib native/fastcdc_nif/src native/fastcdc_nif/Cargo.toml native/fastcdc_nif/Cargo.lock
        native/fastcdc_nif/rust-toolchain.toml mix.exs README.md LICENSE
        CHANGELOG.md SECURITY.md THIRD_PARTY_NOTICES.md) ++ Path.wildcard("checksum-*.exs")
    ]
  end
end
