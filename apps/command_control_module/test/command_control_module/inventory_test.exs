defmodule CommandControlModule.InventoryTest do
  use ExUnit.Case, async: true
  alias CommandControlModule.Inventory

  test "validates immutable bootstrap records without accepting an inventory file" do
    host = %{
      hypervisor_key: "hv-1",
      node_name: "hsm-hv-1@example.test",
      address: "192.0.2.10",
      ram_bytes: 1024,
      vcpus: 1,
      ipam_subnet_id: "subnet-a"
    }

    assert {:ok, [%{state: "disabled"}]} = Inventory.validate([host])
    assert {:error, %{category: :validation}} = Inventory.validate([host, host])
    assert {:error, %{category: :validation}} = Inventory.validate([])
  end
end
