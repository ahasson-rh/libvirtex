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
          adapter.ensure_vm(vm_id, generation, %{
            libvirtex_vm_id: vm_id,
            placement_generation: generation
          })

        :absent ->
          adapter.delete_vm(vm_id, generation)
      end

    {:reply, result, state}
  end
end
