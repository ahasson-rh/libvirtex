defmodule HypervisorSchedulerModule.Config do
  @moduledoc "Validated immutable HSM configuration."

  alias LibvirtexCore.Error

  @enforce_keys [
    :host_id,
    :ram_bytes,
    :vcpus,
    :ipam_subnet_id,
    :libvirt_socket,
    :state_dir,
    :ccm_endpoint,
    :node_name
  ]
  defstruct [
    :host_id,
    :ram_bytes,
    :vcpus,
    :ipam_subnet_id,
    :libvirt_socket,
    :state_dir,
    :ccm_endpoint,
    :node_name,
    labels: %{},
    capabilities: []
  ]

  @spec new(map()) :: {:ok, t()} | {:error, Error.t()}
  def new(attributes) when is_map(attributes) do
    config = struct(__MODULE__, attributes)

    with :ok <-
           strings(config, [
             :host_id,
             :ipam_subnet_id,
             :libvirt_socket,
             :state_dir,
             :ccm_endpoint,
             :node_name
           ]),
         :ok <- positive(config.ram_bytes, :ram_bytes),
         :ok <- positive(config.vcpus, :vcpus) do
      {:ok, config}
    end
  end

  defp strings(config, fields) do
    Enum.find_value(fields, :ok, fn field ->
      if is_binary(Map.fetch!(config, field)) and Map.fetch!(config, field) != "",
        do: nil,
        else: {:error, Error.new(:validation, "#{field} must be configured")}
    end)
  end

  defp positive(value, _field) when is_integer(value) and value > 0, do: :ok
  defp positive(_, field), do: {:error, Error.new(:validation, "#{field} must be positive")}

  @type t :: %__MODULE__{
          host_id: String.t(),
          ram_bytes: pos_integer(),
          vcpus: pos_integer(),
          ipam_subnet_id: String.t(),
          libvirt_socket: String.t(),
          state_dir: String.t(),
          ccm_endpoint: String.t(),
          node_name: String.t(),
          labels: map(),
          capabilities: [atom()]
        }
end
