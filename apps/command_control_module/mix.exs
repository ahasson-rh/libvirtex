defmodule CommandControlModule.MixProject do
  use Mix.Project

  def project do
    [
      app: :command_control_module,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      test_coverage: [summary: [threshold: 80]],
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {CommandControlModule.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:libvirtex_core, in_umbrella: true},
      {:libvirtex_cluster, in_umbrella: true},
      {:hypervisor_scheduler_module, in_umbrella: true},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:jason, "~> 1.4"},
      {:phoenix, "~> 1.8"}
    ]
  end
end
