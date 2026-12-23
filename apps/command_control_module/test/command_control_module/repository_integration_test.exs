defmodule CommandControlModule.RepositoryIntegrationTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias CommandControlModule.{API, Repo}

  alias CommandControlModule.Persistence.{
    Environment,
    Operation,
    OperatorAudit,
    PlanDeployment,
    VMLayoutPlan,
    VMPlacement,
    VMRequest
  }

  alias CommandControlModule.Persistence.WorkflowStore
  alias LibvirtexCore.Domain

  @moduletag :database

  setup_all do
    {:ok, _} = Repo.start_link()
    Ecto.Migrator.run(Repo, :up, all: true)
    :ok
  end

  test "a fresh migrated database enforces immutable plan and active-deployment constraints" do
    environment =
      Repo.insert!(
        Environment.changeset(%Environment{}, %{
          name: "phase-1-test-#{System.unique_integer([:positive])}"
        })
      )

    plan =
      Repo.insert!(
        VMLayoutPlan.changeset(%VMLayoutPlan{}, %{
          environment_id: environment.id,
          version: 1,
          content_hash: "phase-1-hash"
        })
      )

    assert {:ok, deployment} =
             Repo.insert(
               PlanDeployment.changeset(%PlanDeployment{}, %{
                 environment_id: environment.id,
                 plan_id: plan.id,
                 state: "active"
               })
             )

    on_exit(fn ->
      Repo.delete!(deployment)
      Repo.delete!(plan)
      Repo.delete!(environment)
    end)

    assert {:error, changeset} =
             Repo.insert(
               PlanDeployment.changeset(%PlanDeployment{}, %{
                 environment_id: environment.id,
                 plan_id: plan.id,
                 state: "deploying"
               })
             )

    assert {:environment_id, {"has already been taken", _}} =
             List.keyfind(changeset.errors, :environment_id, 0)

    assert_raise Postgrex.Error, fn ->
      Repo.update_all(from(plan_row in VMLayoutPlan, where: plan_row.id == ^plan.id),
        set: [content_hash: "changed"]
      )
    end
  end

  test "workflow store persists and rehydrates an interrupted placement handoff" do
    request = %Domain.VMRequest{
      id: Ecto.UUID.generate(),
      idempotency_key: "workflow-#{System.unique_integer([:positive])}",
      ram_bytes: 1_024,
      vcpus: 1,
      lifecycle_state: :placing
    }

    elected = %{
      generation: 1,
      elected_hsm_id: "hv-workflow",
      elected_offer: %{hsm_id: "hv-workflow", reservation_id: "reservation-workflow"}
    }

    operation = %Domain.Operation{
      id: Ecto.UUID.generate(),
      idempotency_key: request.id <> ":1:ensure",
      step: :ensure_vm,
      state: :running
    }

    assert {:ok, _} = WorkflowStore.persist_request(Repo, request)
    assert {:ok, _} = WorkflowStore.persist_placement(Repo, request.id, elected)
    assert {:ok, _} = WorkflowStore.persist_operation(Repo, operation, request.id)
    assert :ok = WorkflowStore.set_lease(Repo, request.id, "lease-workflow")

    assert [job] = WorkflowStore.recoverable_workflows(Repo)
    assert job.request.id == request.id
    assert job.elected.elected_hsm_id == "hv-workflow"
    assert job.elected.elected_offer.reservation_id == "reservation-workflow"

    assert :ok = WorkflowStore.complete_operation(Repo, %{operation | state: :completed})
    refute Enum.any?(WorkflowStore.recoverable_workflows(Repo), &(&1.request.id == request.id))

    Repo.delete_all(
      from(operation_row in Operation, where: operation_row.vm_request_id == ^request.id)
    )

    Repo.delete_all(from(placement in VMPlacement, where: placement.vm_request_id == ^request.id))
    Repo.delete_all(from(vm_request in VMRequest, where: vm_request.id == ^request.id))
  end

  test "durable VM API is idempotent and records operator audits" do
    key = "api-#{System.unique_integer([:positive])}"
    attributes = %{idempotency_key: key, ram_bytes: 1_024, vcpus: 1}

    assert {:ok, created} = API.create_vm(attributes, "operator-1", Repo)
    assert {:ok, %{id: id}} = API.create_vm(attributes, "operator-1", Repo)
    assert id == created.id
    assert {:ok, %{id: ^id, desired_state: "running"}} = API.get_vm(id, Repo)

    assert {:ok, %{desired_state: "absent", lifecycle_state: "deleting"}} =
             API.delete_vm(id, "delete-#{key}", "operator-1", Repo)

    assert 2 =
             Repo.aggregate(from(audit in OperatorAudit, where: audit.subject_id == ^id), :count)

    Repo.delete_all(from(audit in OperatorAudit, where: audit.subject_id == ^id))
    Repo.delete_all(from(request in VMRequest, where: request.id == ^id))
  end
end
