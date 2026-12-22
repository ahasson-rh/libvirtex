defmodule LibvirtexCluster.Config do
  @moduledoc "Validates the immutable, inventory-rendered cluster contract."
  alias LibvirtexCore.Error

  @default_port_range 9_100..9_199
  @enforce_keys [:role, :mnesia_dir]
  defstruct role: :hsm,
            node_name: nil,
            seed_nodes: [],
            epmd_port: 4369,
            port_range: @default_port_range,
            cookie_file: nil,
            tls_dist_optfile: nil,
            mnesia_dir: nil,
            bootstrap?: false,
            inventory: %{},
            registration_tokens: %{}

  @type t :: %__MODULE__{}
  @spec new(map() | keyword()) :: {:ok, t()} | {:error, Error.t()}
  def new(attributes) when is_list(attributes), do: new(Map.new(attributes))

  def new(attributes) when is_map(attributes) do
    config = struct(__MODULE__, attributes)

    with :ok <- validate_role(config),
         :ok <- validate_directory(config),
         :ok <- validate_bootstrap(config),
         :ok <- validate_distribution(config),
         :ok <- validate_node_identity(config) do
      {:ok, config}
    end
  end

  @spec topology(t()) :: keyword()
  def topology(%__MODULE__{seed_nodes: seeds}) do
    [
      libvirtex: [
        strategy: Cluster.Strategy.Epmd,
        config: [hosts: Enum.map(seeds, &String.to_atom/1)]
      ]
    ]
  end

  defp validate_role(%{role: role}) when role in [:ccm, :hsm], do: :ok
  defp validate_role(_), do: error("role must be :ccm or :hsm")
  defp validate_directory(%{mnesia_dir: dir}) when is_binary(dir) and byte_size(dir) > 0, do: :ok
  defp validate_directory(_), do: error("mnesia_dir must be a persistent directory")

  defp validate_bootstrap(%{role: :hsm, bootstrap?: true}),
    do: error("only a CCM may bootstrap a Mnesia schema")

  defp validate_bootstrap(%{bootstrap?: bootstrap?}) when is_boolean(bootstrap?), do: :ok

  defp validate_bootstrap(_), do: error("bootstrap? must be a boolean")
  # Nil is deliberately limited to non-distributed/local test startup.
  defp validate_distribution(%{node_name: nil, seed_nodes: []}), do: :ok

  defp validate_distribution(config) do
    if long_name?(config.node_name) and Enum.all?(config.seed_nodes, &long_name?/1) and
         valid_ports?(config.port_range) and config.epmd_port in 1..65_535 and
         readable_file?(config.cookie_file) and readable_file?(config.tls_dist_optfile),
       do: :ok,
       else: error("invalid TLS distribution configuration")
  end

  defp validate_node_identity(%{node_name: nil}), do: :ok

  defp validate_node_identity(%{node_name: node_name}) do
    if Node.alive?() and Atom.to_string(node()) == node_name,
      do: :ok,
      else: error("running Erlang node does not match configured long node name")
  end

  defp long_name?(name) when is_binary(name), do: String.match?(name, ~r/^[^@\s]+@[^@\s.]+\..+$/)
  defp long_name?(_), do: false
  defp valid_ports?(first..last//_), do: first in 1..65_535 and last in first..65_535
  defp valid_ports?(_), do: false

  defp readable_file?(path) when is_binary(path),
    do: match?({:ok, %File.Stat{type: :regular}}, File.stat(path))

  defp readable_file?(_), do: false
  defp error(message), do: {:error, Error.new(:validation, message, operation: :cluster_startup)}
end
