defmodule HypervisorSchedulerModule.VMStore do
  use GenServer

  alias LibvirtexCore.Error

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def put(server, record), do: GenServer.call(server, {:put, record})
  def delete(server, vm_id), do: GenServer.call(server, {:delete, vm_id})
  def observe(server, domains), do: GenServer.call(server, {:observe, domains})
  def all(server), do: GenServer.call(server, :all)

  def init(options) do
    path = Path.join(Keyword.fetch!(options, :state_dir), "vms.term")
    File.mkdir_p!(Path.dirname(path))

    records =
      case File.read(path) do
        {:ok, b} -> :erlang.binary_to_term(b, [:safe])
        {:error, :enoent} -> %{}
      end

    {:ok, %{path: path, records: records}}
  end

  def handle_call({:put, record}, _from, state) do
    case Map.get(state.records, record.vm_id) do
      nil ->
        {:reply, :ok, persist(%{state | records: Map.put(state.records, record.vm_id, record)})}

      %{generation: generation} when generation == record.generation ->
        {:reply, :ok, persist(%{state | records: Map.put(state.records, record.vm_id, record)})}

      _ ->
        {:reply, {:error, Error.new(:conflict, "placement generation does not match stored VM")},
         state}
    end
  end

  def handle_call({:delete, vm_id}, _from, state),
    do: {:reply, :ok, persist(%{state | records: Map.delete(state.records, vm_id)})}

  def handle_call({:observe, domains}, _from, state) do
    records =
      Enum.reduce(domains, state.records, fn
        %{managed?: true, vm_id: vm_id, generation: generation} = domain, records ->
          case Map.get(records, vm_id) do
            %{generation: ^generation} = record ->
              Map.put(records, vm_id, Map.put(record, :observed, Map.drop(domain, [:managed?])))

            _ ->
              records
          end

        _, records ->
          records
      end)

    next_state =
      if records == state.records, do: state, else: persist(%{state | records: records})

    {:reply, Map.values(records), next_state}
  end

  def handle_call(:all, _from, state), do: {:reply, Map.values(state.records), state}

  defp persist(state),
    do:
      (
        File.write!(state.path <> ".tmp", :erlang.term_to_binary(state.records))
        File.rename!(state.path <> ".tmp", state.path)
        state
      )
end
