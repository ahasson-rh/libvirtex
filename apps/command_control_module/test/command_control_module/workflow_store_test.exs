defmodule CommandControlModule.WorkflowStoreTest do
  use ExUnit.Case, async: false

  alias CommandControlModule.Persistence.WorkflowStore
  alias LibvirtexCore.Domain

  defmodule RepoStub do
    def insert(changeset, _options), do: {:ok, Ecto.Changeset.apply_action!(changeset, :insert)}
    def update_all(_query, _options), do: {1, nil}
    def all(_query), do: Application.fetch_env!(:command_control_module, :workflow_store_rows)
  end

  setup do
    on_exit(fn -> Application.delete_env(:command_control_module, :workflow_store_rows) end)
    :ok
  end

  test "maps durable workflow actions through the repository boundary" do
    request = request(Ecto.UUID.generate())
    operation = operation(request.id, :ensure_vm, :running)
    elected = elected()

    assert {:ok, _} = WorkflowStore.persist_request(RepoStub, request)
    assert :ok = WorkflowStore.update_request(RepoStub, %{request | lifecycle_state: :running})
    assert {:ok, _} = WorkflowStore.persist_placement(RepoStub, request.id, elected)
    assert :ok = WorkflowStore.set_lease(RepoStub, request.id, "lease-1")
    assert {:ok, _} = WorkflowStore.persist_operation(RepoStub, operation, request.id)
    assert :ok = WorkflowStore.complete_operation(RepoStub, %{operation | state: :completed})
  end

  test "rehydrates provisioning and deletion work from durable rows" do
    request = persistence_request("request-1")
    placement = persistence_placement(request.id)

    Application.put_env(
      :command_control_module,
      :workflow_store_rows,
      [{request, placement, persistence_operation(request.id, "ensure_vm")}]
    )

    assert [provision] = WorkflowStore.recoverable_workflows(RepoStub)
    assert provision.request.id == request.id
    assert provision.elected.elected_hsm_id == "hsm-1"

    Application.put_env(
      :command_control_module,
      :workflow_store_rows,
      [{request, placement, persistence_operation(request.id, "delete_vm")}]
    )

    assert [%{action: :delete, placement: %{lease_ref: "lease-1"}}] =
             WorkflowStore.recoverable_workflows(RepoStub)

    assert [_] = WorkflowStore.incomplete_operations(RepoStub)
  end

  defp request(id) do
    %Domain.VMRequest{
      id: id,
      idempotency_key: "#{id}-key",
      ram_bytes: 1024,
      vcpus: 1,
      lifecycle_state: :placing
    }
  end

  defp operation(request_id, step, state) do
    %Domain.Operation{
      id: Ecto.UUID.generate(),
      idempotency_key: "#{request_id}:#{step}",
      step: step,
      state: state
    }
  end

  defp elected,
    do: %{
      generation: 1,
      elected_hsm_id: "hsm-1",
      elected_offer: %{hsm_id: "hsm-1", reservation_id: "reservation-1"}
    }

  defp persistence_request(id) do
    %CommandControlModule.Persistence.VMRequest{
      id: id,
      idempotency_key: "#{id}-key",
      role: "worker",
      ram_bytes: 1024,
      vcpus: 1,
      desired_state: "running",
      lifecycle_state: "placing"
    }
  end

  defp persistence_placement(request_id) do
    %CommandControlModule.Persistence.VMPlacement{
      vm_request_id: request_id,
      hypervisor_key: "hsm-1",
      reservation_id: "reservation-1",
      generation: 1,
      lease_ref: "lease-1"
    }
  end

  defp persistence_operation(request_id, step) do
    %CommandControlModule.Persistence.Operation{
      vm_request_id: request_id,
      idempotency_key: "#{request_id}:#{step}",
      step: step,
      state: "running"
    }
  end
end
