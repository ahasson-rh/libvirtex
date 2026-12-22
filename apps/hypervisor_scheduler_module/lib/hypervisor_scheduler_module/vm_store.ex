defmodule HypervisorSchedulerModule.VMStore do
  use GenServer

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def put(server, record), do: GenServer.call(server, {:put, record})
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

  def handle_call({:put, record}, _from, state),
    do: {:reply, :ok, persist(%{state | records: Map.put(state.records, record.vm_id, record)})}

  def handle_call(:all, _from, state), do: {:reply, Map.values(state.records), state}

  defp persist(state),
    do:
      (
        File.write!(state.path <> ".tmp", :erlang.term_to_binary(state.records))
        File.rename!(state.path <> ".tmp", state.path)
        state
      )
end
