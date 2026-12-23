defmodule HypervisorSchedulerModule.MixProject do
  use Mix.Project

  def project do
    [
      app: :hypervisor_scheduler_module,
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
      mod: {HypervisorSchedulerModule.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [{:libvirtex_core, in_umbrella: true}, {:libvirtex_cluster, in_umbrella: true}]
  end
end
