defmodule CommandControlModule.FleetController do
  @moduledoc "HTTP boundary for CCM-owned hypervisor fleet state."
  use Phoenix.Controller, formats: [:json]

  alias CommandControlModule.Fleet
  alias LibvirtexCore.Error

  def index(conn, _params),
    do: json(conn, %{hypervisors: Enum.map(Fleet.all(fleet()), &host_json/1)})

  def update(conn, %{"id" => id, "state" => state}) do
    case state_from_json(state) do
      {:ok, state} ->
        case Fleet.set_state(fleet(), id, state) do
          :ok ->
            {:ok, host} = Fleet.get(fleet(), id)
            json(conn, host_json(host))

          {:error, error} ->
            conn |> put_status(:unprocessable_entity) |> json(error_json(error))
        end

      {:error, error} ->
        conn |> put_status(:unprocessable_entity) |> json(error_json(error))
    end
  end

  def update(conn, _params),
    do:
      conn
      |> put_status(:unprocessable_entity)
      |> json(error_json(Error.new(:validation, "invalid fleet state")))

  defp fleet, do: Application.get_env(:command_control_module, :fleet, Fleet)

  defp state_from_json(state) when state in ["enabled", "disabled", "draining"],
    do: {:ok, String.to_existing_atom(state)}

  defp state_from_json(_), do: {:error, Error.new(:validation, "invalid fleet state")}

  defp host_json(host),
    do: %{
      id: host.hypervisor_key,
      node_name: host.node_name,
      state: host.state,
      labels: host.labels || %{},
      capabilities: host.capabilities || []
    }

  defp error_json(%{message: message}), do: %{error: %{message: message}}
end
