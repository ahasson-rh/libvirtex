defmodule CommandControlModule.Persistence.WorkflowStore do
  @moduledoc "PostgreSQL persistence boundary for idempotent CCM workflow handoffs."

  import Ecto.Query

  alias CommandControlModule.Persistence.{Operation, VMPlacement, VMRequest}
  alias LibvirtexCore.Domain

  def persist_request(repo \\ CommandControlModule.Repo, %Domain.VMRequest{} = request) do
    attributes = %{
      id: request.id,
      idempotency_key: request.idempotency_key,
      workload_id: request.workload_id,
      role: Atom.to_string(request.role),
      ram_bytes: request.ram_bytes,
      vcpus: request.vcpus,
      desired_state: Atom.to_string(request.desired_state),
      lifecycle_state: Atom.to_string(request.lifecycle_state),
      network: request.network,
      image: request.image,
      failure: error_map(request.failure)
    }

    repo.insert(VMRequest.changeset(%VMRequest{}, attributes),
      on_conflict: :nothing,
      conflict_target: :idempotency_key
    )
  end

  def update_request(repo \\ CommandControlModule.Repo, %Domain.VMRequest{} = request) do
    from(vm_request in VMRequest, where: vm_request.id == ^request.id)
    |> repo.update_all(
      set: [
        lifecycle_state: Atom.to_string(request.lifecycle_state),
        desired_state: Atom.to_string(request.desired_state),
        failure: error_map(request.failure),
        updated_at: DateTime.utc_now()
      ]
    )

    :ok
  end

  def persist_operation(
        repo \\ CommandControlModule.Repo,
        %Domain.Operation{} = operation,
        request_id
      ) do
    attributes = %{
      id: operation.id,
      vm_request_id: request_id,
      idempotency_key: operation.idempotency_key,
      step: Atom.to_string(operation.step),
      state: Atom.to_string(operation.state),
      retry_count: operation.retry_count,
      error: error_map(operation.error)
    }

    repo.insert(Operation.changeset(%Operation{}, attributes),
      on_conflict: :nothing,
      conflict_target: :idempotency_key
    )
  end

  def complete_operation(repo \\ CommandControlModule.Repo, %Domain.Operation{} = operation) do
    from(operation_row in Operation,
      where: operation_row.idempotency_key == ^operation.idempotency_key
    )
    |> repo.update_all(
      set: [
        state: Atom.to_string(operation.state),
        error: error_map(operation.error),
        updated_at: DateTime.utc_now()
      ]
    )

    :ok
  end

  def persist_placement(repo \\ CommandControlModule.Repo, request_id, elected, state \\ :elected) do
    offer = elected.elected_offer

    attributes = %{
      id: Ecto.UUID.generate(),
      vm_request_id: request_id,
      hypervisor_key: elected.elected_hsm_id,
      reservation_id: offer.reservation_id,
      generation: elected.generation,
      state: Atom.to_string(state)
    }

    repo.insert(VMPlacement.changeset(%VMPlacement{}, attributes),
      on_conflict: {:replace, [:state, :updated_at]},
      conflict_target: :vm_request_id
    )
  end

  def set_lease(repo \\ CommandControlModule.Repo, request_id, lease_ref) do
    from(placement in VMPlacement, where: placement.vm_request_id == ^request_id)
    |> repo.update_all(set: [lease_ref: to_string(lease_ref), updated_at: DateTime.utc_now()])

    :ok
  end

  def incomplete_operations(repo \\ CommandControlModule.Repo) do
    from(operation in Operation,
      where: operation.state in ["pending", "running"],
      order_by: [asc: operation.inserted_at]
    )
    |> repo.all()
  end

  @doc "Returns enough durable context to replay each interrupted workflow idempotently."
  def recoverable_workflows(repo \\ CommandControlModule.Repo) do
    from(operation in Operation,
      join: request in VMRequest,
      on: request.id == operation.vm_request_id,
      join: placement in VMPlacement,
      on: placement.vm_request_id == request.id,
      where: operation.state in ["pending", "running"],
      distinct: request.id,
      select: {request, placement, operation}
    )
    |> repo.all()
    |> Enum.map(fn {request, placement, operation} ->
      if operation.step in ["delete_vm", "release_ip", "release_reservation"] do
        %{
          action: :delete,
          request: domain_request(request, :running),
          placement: placement(placement)
        }
      else
        %{
          action: :provision,
          request: domain_request(request, :placing),
          elected: elected(placement)
        }
      end
    end)
  end

  defp error_map(nil), do: nil

  defp error_map(%{category: category, message: message}),
    do: %{category: to_string(category), message: message}

  defp domain_request(request, lifecycle_state) do
    %Domain.VMRequest{
      id: request.id,
      idempotency_key: request.idempotency_key,
      workload_id: request.workload_id,
      role: String.to_existing_atom(request.role),
      ram_bytes: request.ram_bytes,
      vcpus: request.vcpus,
      desired_state: String.to_existing_atom(request.desired_state),
      lifecycle_state: lifecycle_state,
      network: request.network,
      image: request.image
    }
  end

  defp elected(placement) do
    %{
      generation: placement.generation,
      elected_hsm_id: placement.hypervisor_key,
      elected_offer: %{hsm_id: placement.hypervisor_key, reservation_id: placement.reservation_id}
    }
  end

  defp placement(placement) do
    %{
      hypervisor_id: placement.hypervisor_key,
      generation: placement.generation,
      reservation_id: placement.reservation_id,
      lease_ref: placement.lease_ref
    }
  end
end
