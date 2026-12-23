defmodule CommandControlModule.PersistenceTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.Persistence.{
    Environment,
    Hypervisor,
    InventorySnapshot,
    Operation,
    PlanDeployment,
    VMLayoutPlan,
    VMPlacement,
    VMRequest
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

  test "VM request and operation changesets protect idempotent workflow identities" do
    request =
      VMRequest.changeset(%VMRequest{}, %{
        id: Ecto.UUID.generate(),
        idempotency_key: "create-vm-1",
        role: "worker",
        ram_bytes: 1_024,
        vcpus: 1,
        desired_state: "running",
        lifecycle_state: "requested"
      })

    assert request.valid?

    operation =
      Operation.changeset(%Operation{}, %{
        id: Ecto.UUID.generate(),
        idempotency_key: "create-vm-1:publish",
        step: "publish",
        state: "completed",
        retry_count: 0
      })

    assert operation.valid?

    assert VMPlacement.changeset(%VMPlacement{}, %{
             id: Ecto.UUID.generate(),
             vm_request_id: Ecto.UUID.generate(),
             hypervisor_key: "hv-01",
             reservation_id: "reservation-1",
             generation: 1,
             state: "elected"
           }).valid?

    refute VMRequest.changeset(%VMRequest{}, %{id: Ecto.UUID.generate()}).valid?
    refute Operation.changeset(%Operation{}, %{id: Ecto.UUID.generate(), retry_count: -1}).valid?
  end
end
