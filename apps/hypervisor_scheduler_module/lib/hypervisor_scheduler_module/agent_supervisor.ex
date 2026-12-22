defmodule HypervisorSchedulerModule.AgentSupervisor do
  def ensure(supervisor, record) do
    name = {:via, Registry, {HypervisorSchedulerModule.VMRegistry, record.vm_id}}

    case Registry.lookup(HypervisorSchedulerModule.VMRegistry, record.vm_id) do
      [{pid, _}] ->
        {:ok, pid}

      [] ->
        DynamicSupervisor.start_child(
          supervisor,
          {HypervisorSchedulerModule.VMAgent, [name: name] ++ Map.to_list(record)}
        )
    end
  end

  def recover(supervisor, store),
    do: Enum.map(HypervisorSchedulerModule.VMStore.all(store), &ensure(supervisor, &1))
end
