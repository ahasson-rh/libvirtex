defmodule CommandControlModule.Inventory do
  @moduledoc "Validates Ansible-rendered bootstrap hypervisors and replaces the CCM snapshot."

  alias CommandControlModule.Persistence.{Hypervisor, InventorySnapshot}
  alias LibvirtexCore.Error

  @required [:hypervisor_key, :node_name, :address, :ram_bytes, :vcpus, :ipam_subnet_id]

  @spec validate([map()]) :: {:ok, [map()]} | {:error, Error.t()}
  def validate(hypervisors) when is_list(hypervisors) and hypervisors != [] do
    with :ok <- unique?(hypervisors, :hypervisor_key),
         :ok <- unique?(hypervisors, :node_name),
         :ok <- validate_entries(hypervisors) do
      {:ok, Enum.map(hypervisors, &Map.put_new(&1, :state, "disabled"))}
    end
  end

  def validate(_),
    do: {:error, Error.new(:validation, "bootstrap_hypervisors must be a non-empty list")}

  @doc "Atomically installs the rendered snapshot; it never reads an inventory file."
  @spec replace(module(), [map()], String.t()) :: {:ok, InventorySnapshot.t()} | {:error, term()}
  def replace(repo \\ CommandControlModule.Repo, hypervisors, content_hash)
      when is_binary(content_hash) do
    with {:ok, hypervisors} <- validate(hypervisors) do
      repo.transaction(fn ->
        repo.delete_all(Hypervisor)

        snapshot =
          repo.insert!(
            InventorySnapshot.changeset(%InventorySnapshot{}, %{content_hash: content_hash})
          )

        Enum.each(hypervisors, fn attributes ->
          attributes = Map.put(attributes, :inventory_snapshot_id, snapshot.id)
          repo.insert!(Hypervisor.changeset(%Hypervisor{}, attributes))
        end)

        snapshot
      end)
      |> case do
        {:ok, snapshot} -> {:ok, snapshot}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp validate_entries(entries) do
    Enum.find_value(entries, :ok, fn entry ->
      missing = Enum.find(@required, &missing?(entry[&1]))

      cond do
        missing ->
          {:error, Error.new(:validation, "bootstrap hypervisor #{missing} must be configured")}

        not (is_integer(entry.ram_bytes) and entry.ram_bytes > 0) ->
          {:error, Error.new(:validation, "hypervisor ram_bytes must be positive")}

        not (is_integer(entry.vcpus) and entry.vcpus > 0) ->
          {:error, Error.new(:validation, "hypervisor vcpus must be positive")}

        true ->
          nil
      end
    end)
  end

  defp unique?(entries, field) do
    if entries |> Enum.map(&Map.get(&1, field)) |> Enum.uniq() |> length() == length(entries),
      do: :ok,
      else:
        {:error, Error.new(:validation, "bootstrap hypervisor #{field} values must be unique")}
  end

  defp missing?(value) when is_binary(value), do: value == ""
  defp missing?(nil), do: true
  defp missing?(_value), do: false
end
