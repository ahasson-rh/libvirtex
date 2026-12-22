defmodule CommandControlModule.PersistenceTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.Persistence.{
    Environment,
    Hypervisor,
    InventorySnapshot,
    PlanDeployment,
    VMLayoutPlan
  }

  test "changesets validate durable identities before persistence" do
    environment = Environment.changeset(%Environment{}, %{name: "stage"})
    assert environment.valid?

    plan =
      VMLayoutPlan.changeset(%VMLayoutPlan{}, %{
        environment_id: Ecto.UUID.generate(),
        version: 1,
        content_hash: "hash"
      })

    assert plan.valid?

    deployment =
      PlanDeployment.changeset(%PlanDeployment{}, %{
        environment_id: Ecto.UUID.generate(),
        plan_id: Ecto.UUID.generate(),
        state: "active"
      })

    assert deployment.valid?
  end

  test "changesets reject invalid capacity and lifecycle values" do
    refute InventorySnapshot.changeset(%InventorySnapshot{}, %{}).valid?

    hypervisor =
      Hypervisor.changeset(%Hypervisor{}, %{
        inventory_snapshot_id: Ecto.UUID.generate(),
        hypervisor_key: "hv-01",
        node_name: "hsm-hv-01@example.test",
        address: "192.0.2.21",
        ram_bytes: 0,
        vcpus: 0,
        ipam_subnet_id: "subnet",
        state: "disabled"
      })

    refute hypervisor.valid?

    deployment =
      PlanDeployment.changeset(%PlanDeployment{}, %{
        environment_id: Ecto.UUID.generate(),
        plan_id: Ecto.UUID.generate(),
        state: "invalid"
      })

    refute deployment.valid?
  end
end
