defmodule LibvirtexCluster.MixProject do
  use Mix.Project

  def project do
    [
      app: :libvirtex_cluster,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      test_coverage: [
        summary: [threshold: 80],
        ignore_modules: [LibvirtexCluster.MnesiaStore]
      ],
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :mnesia],
      mod: {LibvirtexCluster.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:libvirtex_core, in_umbrella: true},
      {:libcluster, "~> 3.5"}
    ]
  end
end
