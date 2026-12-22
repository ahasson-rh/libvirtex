defmodule LibvirtexCluster.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    config = Application.get_env(:libvirtex_cluster, :runtime_config)

    if is_nil(config) do
      Supervisor.start_link([], strategy: :one_for_one, name: LibvirtexCluster.Supervisor)
    else
      with {:ok, runtime} <- LibvirtexCluster.Config.new(config) do
        children =
          topology_children(runtime) ++
            [{LibvirtexCluster.Registry, name: LibvirtexCluster.Registry, config: runtime}]

        # See https://hexdocs.pm/elixir/Supervisor.html
        # for other strategies and supported options
        opts = [strategy: :one_for_one, name: LibvirtexCluster.Supervisor]
        Supervisor.start_link(children, opts)
      end
    end
  end

  defp topology_children(%{node_name: nil}), do: []

  defp topology_children(config) do
    # libcluster is intentionally limited to inventory-rendered EPMD peers.
    [
      {Cluster.Supervisor,
       [LibvirtexCluster.Config.topology(config), [name: LibvirtexCluster.ClusterSupervisor]]}
    ]
  end
end
