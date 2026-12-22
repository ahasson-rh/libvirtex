defmodule HypervisorSchedulerModule.AgentSupervisor do
  def ensure(supervisor, record, adapter) do
    name = {:via, Registry, {HypervisorSchedulerModule.VMRegistry, record.vm_id}}

    case Registry.lookup(HypervisorSchedulerModule.VMRegistry, record.vm_id) do
      [{pid, _}] ->
        {:ok, pid}

      [] ->
        DynamicSupervisor.start_child(
          supervisor,
          {HypervisorSchedulerModule.VMAgent,
           [name: name, adapter: adapter] ++ Map.to_list(record)}
        )
    end
  end

  def recover(supervisor, store, adapter),
    do: Enum.map(HypervisorSchedulerModule.VMStore.all(store), &ensure(supervisor, &1, adapter))

  def stop(supervisor, vm_id) do
    case Registry.lookup(HypervisorSchedulerModule.VMRegistry, vm_id) do
      [{pid, _}] ->
        case DynamicSupervisor.terminate_child(supervisor, pid) do
          {:error, :not_found} -> :ok
          result -> result
        end

      [] ->
        :ok
    end
  end
end
