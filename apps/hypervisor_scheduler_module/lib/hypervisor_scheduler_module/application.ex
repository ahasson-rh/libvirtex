defmodule HypervisorSchedulerModule.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    runtime = Application.get_env(:hypervisor_scheduler_module, :runtime_config)

    children =
      [
        {Registry, keys: :unique, name: HypervisorSchedulerModule.VMRegistry},
        {DynamicSupervisor,
         strategy: :one_for_one, name: HypervisorSchedulerModule.VMAgentSupervisor}
      ] ++ runtime_children(runtime)

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: HypervisorSchedulerModule.Supervisor]

    with {:ok, supervisor} <- Supervisor.start_link(children, opts) do
      if runtime,
        do:
          HypervisorSchedulerModule.AgentSupervisor.recover(
            HypervisorSchedulerModule.VMAgentSupervisor,
            HypervisorSchedulerModule.VMStore,
            Map.get(runtime, :libvirt_adapter, HypervisorSchedulerModule.VirshAdapter)
          )

      {:ok, supervisor}
    end
  end

  defp runtime_children(nil), do: []

  defp runtime_children(attributes) do
    {:ok, config} = HypervisorSchedulerModule.Config.new(attributes)

    [
      {HypervisorSchedulerModule.Ledger,
       name: HypervisorSchedulerModule.Ledger, state_dir: config.state_dir},
      {HypervisorSchedulerModule.VMStore,
       name: HypervisorSchedulerModule.VMStore, state_dir: config.state_dir},
      {HypervisorSchedulerModule.CommandStore,
       name: HypervisorSchedulerModule.CommandStore, state_dir: config.state_dir},
      {HypervisorSchedulerModule.Reporter,
       name: HypervisorSchedulerModule.Reporter,
       sink: Map.get(attributes, :report_sink, fn _ -> :ok end),
       snapshot: fn -> %{type: :heartbeat, host_id: config.host_id} end},
      {HypervisorSchedulerModule.Scheduler,
       name: HypervisorSchedulerModule.Scheduler,
       config: config,
       ledger: HypervisorSchedulerModule.Ledger,
       store: HypervisorSchedulerModule.VMStore,
       command_store: HypervisorSchedulerModule.CommandStore,
       agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
       adapter: Map.get(attributes, :libvirt_adapter, HypervisorSchedulerModule.VirshAdapter),
       reporter: HypervisorSchedulerModule.Reporter,
       offer_authority: Map.get(attributes, :offer_authority)},
      {HypervisorSchedulerModule.Observer,
       name: HypervisorSchedulerModule.Observer,
       adapter: Map.get(attributes, :libvirt_adapter, HypervisorSchedulerModule.VirshAdapter),
       store: HypervisorSchedulerModule.VMStore,
       scheduler: HypervisorSchedulerModule.Scheduler,
       reporter: HypervisorSchedulerModule.Reporter,
       interval: Map.get(attributes, :observer_interval, 30_000)}
    ]
  end
end
