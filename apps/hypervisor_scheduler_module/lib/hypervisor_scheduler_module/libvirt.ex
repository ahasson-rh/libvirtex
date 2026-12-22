defmodule HypervisorSchedulerModule.Libvirt do
  @moduledoc "Boundary for libvirt observation and generation-safe domain mutation."

  @callback observe() :: {:ok, [map()]} | {:error, term()}
  @callback ensure_vm(String.t(), non_neg_integer(), map()) :: :ok | {:error, term()}
  @callback delete_vm(String.t(), non_neg_integer()) :: :ok | {:error, term()}
end

defmodule HypervisorSchedulerModule.VMAgent do
  @moduledoc "One supervised reconciliation process for one Libvirtex VM identity."
  use GenServer

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name))

  def reconcile(pid), do: GenServer.call(pid, :reconcile)
  def reconcile(pid, record), do: GenServer.call(pid, {:reconcile, record})

  @impl true
  def init(options), do: {:ok, Map.new(options)}

  @impl true
  def handle_call(
        :reconcile,
        _from,
        %{adapter: adapter, vm_id: vm_id, generation: generation, desired: desired} = state
      ) do
    result =
      case desired do
        :running ->
          ensure(adapter, vm_id, generation, state.domain_spec)

        :absent ->
          adapter.delete_vm(vm_id, generation)
      end

    {:reply, result, state}
  end

  def handle_call({:reconcile, %{vm_id: vm_id, generation: generation} = record}, _from, state)
      when vm_id == state.vm_id and generation == state.generation do
    state = Map.merge(state, Map.take(record, [:desired, :domain_spec]))
    {:reply, execute(state), state}
  end

  def handle_call({:reconcile, _record}, _from, state),
    do:
      {:reply, {:error, LibvirtexCore.Error.new(:conflict, "placement generation mismatch")},
       state}

  defp execute(%{
         adapter: adapter,
         vm_id: vm_id,
         generation: generation,
         desired: desired,
         domain_spec: domain_spec
       }) do
    case desired do
      :running ->
        ensure(adapter, vm_id, generation, domain_spec)

      :absent ->
        adapter.delete_vm(vm_id, generation)
    end
  end

  defp ensure(adapter, vm_id, generation, domain_spec) do
    with {:ok, domain_xml} <-
           HypervisorSchedulerModule.DomainDefinition.build(vm_id, generation, domain_spec) do
      adapter.ensure_vm(vm_id, generation, %{
        libvirtex_vm_id: vm_id,
        placement_generation: generation,
        domain_xml: domain_xml
      })
    end
  end
end
