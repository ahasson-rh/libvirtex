defmodule CommandControlModule.FleetTest do
  use ExUnit.Case, async: true
  alias CommandControlModule.Fleet

  setup do
    name = String.to_atom("fleet_#{System.unique_integer([:positive])}")

    inventory = [
      %{
        hypervisor_key: "hv-1",
        node_name: "hsm-hv-1@example.test",
        labels: %{rack: "a"},
        capabilities: ["kvm"]
      }
    ]

    start_supervised!({Fleet, name: name, inventory: inventory})
    %{fleet: name}
  end

  test "matches registration to inventory and excludes drained HSMs", %{fleet: fleet} do
    assert {:ok, %{state: :enabled}} =
             Fleet.register(fleet, %{hsm_id: "hv-1", node_name: "hsm-hv-1@example.test"})

    assert [%{hypervisor_key: "hv-1"}] =
             Fleet.eligible(fleet, %{
               required_host_labels: %{rack: "a"},
               required_capabilities: ["kvm"]
             })

    assert :ok = Fleet.set_state(fleet, "hv-1", :draining)
    assert [] = Fleet.eligible(fleet, %{required_host_labels: %{}, required_capabilities: []})

    assert {:error, %{category: :authentication}} =
             Fleet.register(fleet, %{hsm_id: "unknown", node_name: "nope"})
  end
end
