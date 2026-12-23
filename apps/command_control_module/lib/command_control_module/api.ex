defmodule CommandControlModule.API do
  @moduledoc "Durable Phase 4 VM request API boundary."
  import Ecto.Query

  alias CommandControlModule.Persistence.{OperatorAudit, VMRequest}
  alias CommandControlModule.Repo
  alias LibvirtexCore.{Error, Domain}

  def create_vm(attributes, actor \\ "api", repo \\ default_repo()) do
    with {:ok, request} <- domain_request(attributes) do
      repo.transaction(fn ->
        case repo.one(
               from(row in VMRequest, where: row.idempotency_key == ^request.idempotency_key)
             ) do
          nil ->
            persisted =
              repo.insert!(VMRequest.changeset(%VMRequest{}, persistence_attributes(request)))

            audit!(repo, actor, "vm.create", persisted.id, %{
              idempotency_key: request.idempotency_key
            })

            persisted

          persisted ->
            persisted
        end
      end)
      |> unwrap_transaction()
    end
  end

  def get_vm(id, repo \\ default_repo()),
    do: if(request = repo.get(VMRequest, id), do: {:ok, request}, else: :not_found)

  def delete_vm(id, idempotency_key, actor \\ "api", repo \\ default_repo()) do
    repo.transaction(fn ->
      case repo.get(VMRequest, id) do
        nil ->
          repo.rollback(Error.new(:validation, "unknown VM request"))

        %{desired_state: "absent"} = request ->
          request

        request ->
          request =
            repo.update!(
              VMRequest.changeset(request, %{desired_state: "absent", lifecycle_state: "deleting"})
            )

          audit!(repo, actor, "vm.delete", request.id, %{idempotency_key: idempotency_key})
          request
      end
    end)
    |> unwrap_transaction()
  end

  defp domain_request(attributes) do
    attributes
    |> atomize_keys()
    |> Map.put_new(:id, Ecto.UUID.generate())
    |> Map.put_new(:role, :worker)
    |> Map.put_new(:desired_state, :running)
    |> Map.put_new(:lifecycle_state, :requested)
    |> Domain.VMRequest.new()
  end

  defp persistence_attributes(request),
    do: %{
      id: request.id,
      idempotency_key: request.idempotency_key,
      workload_id: request.workload_id,
      role: Atom.to_string(request.role),
      ram_bytes: request.ram_bytes,
      vcpus: request.vcpus,
      desired_state: Atom.to_string(request.desired_state),
      lifecycle_state: Atom.to_string(request.lifecycle_state),
      network: request.network,
      image: request.image
    }

  defp audit!(repo, actor, action, subject_id, details) do
    repo.insert!(
      OperatorAudit.changeset(%OperatorAudit{}, %{
        id: Ecto.UUID.generate(),
        actor: actor,
        action: action,
        subject_type: "vm_request",
        subject_id: subject_id,
        details: details
      })
    )
  end

  defp unwrap_transaction({:ok, request}), do: {:ok, request}
  defp unwrap_transaction({:error, error}), do: {:error, error}

  defp default_repo,
    do: Application.get_env(:command_control_module, :api_repo, Repo)

  defp atomize_keys(attributes) when is_map(attributes) do
    Map.new(attributes, fn {key, value} ->
      {if(is_binary(key), do: String.to_existing_atom(key), else: key), value}
    end)
  end
end
