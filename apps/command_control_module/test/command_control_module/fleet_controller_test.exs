defmodule CommandControlModule.FleetControllerTest do
  use ExUnit.Case, async: false
  import Phoenix.ConnTest
  import Plug.Conn

  alias CommandControlModule.Fleet

  @endpoint CommandControlModule.Endpoint

  setup do
    name = String.to_atom("fleet_http_#{System.unique_integer([:positive])}")

    {:ok, fleet} =
      Fleet.start_link(
        name: name,
        inventory: [
          %{
            hypervisor_key: "hv-1",
            node_name: "hsm-hv-1@example.test",
            labels: %{"zone" => "a"},
            capabilities: ["kvm"]
          }
        ]
      )

    Application.put_env(:command_control_module, :fleet, name)

    _endpoint =
      case CommandControlModule.Endpoint.start_link() do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    on_exit(fn ->
      Application.delete_env(:command_control_module, :fleet)
      if Process.alive?(fleet), do: GenServer.stop(fleet)
    end)

    :ok
  end

  test "lists the configured fleet and changes an HSM state" do
    index = build_conn() |> get("/api/v1/hypervisors")
    assert index.status == 200

    assert %{"hypervisors" => [%{"id" => "hv-1", "state" => "disabled"}]} =
             Jason.decode!(index.resp_body)

    update =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> patch("/api/v1/hypervisors/hv-1", %{state: "draining"})

    assert update.status == 200
    assert %{"id" => "hv-1", "state" => "draining"} = Jason.decode!(update.resp_body)
  end

  test "rejects invalid state changes as validation errors" do
    response =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> patch("/api/v1/hypervisors/hv-1", %{state: "offline"})

    assert response.status == 422
    assert %{"error" => %{"message" => "invalid fleet state"}} = Jason.decode!(response.resp_body)
  end
end
