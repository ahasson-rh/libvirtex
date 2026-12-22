defmodule HypervisorSchedulerModule.Scheduler do
  @moduledoc "Idempotent HSM command boundary and local admission authority."
  use GenServer

  alias LibvirtexCore.Error
  alias HypervisorSchedulerModule.Ledger

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.fetch!(options, :name))

  def offer(server, command), do: GenServer.call(server, {:offer, command})

  def commit(server, idempotency_key, reservation_id),
    do: GenServer.call(server, {:commit, idempotency_key, reservation_id})

  def release(server, idempotency_key, reservation_id),
    do: GenServer.call(server, {:release, idempotency_key, reservation_id})

  def report_observed_usage(server, usage), do: GenServer.cast(server, {:observed_usage, usage})
  def register(server), do: GenServer.call(server, :register)

  @impl true
  def init(options) do
    {:ok,
     %{
       config: Keyword.fetch!(options, :config),
       ledger: Keyword.fetch!(options, :ledger),
       observed: %{ram_bytes: 0, vcpus: 0},
       commands: %{}
     }}
  end

  @impl true
  def handle_call(:register, _from, state),
    do:
      reply_once(
        state,
        {:register, state.config.host_id},
        {:ok, %{host_id: state.config.host_id, node_name: state.config.node_name}}
      )

  def handle_call({:offer, command}, _from, state),
    do:
      reply_once(state, {:offer, command.idempotency_key}, fn -> offer_command(state, command) end)

  def handle_call({:commit, key, reservation_id}, _from, state),
    do: reply_once(state, {:commit, key}, fn -> Ledger.commit(state.ledger, reservation_id) end)

  def handle_call({:release, key, reservation_id}, _from, state),
    do: reply_once(state, {:release, key}, fn -> Ledger.release(state.ledger, reservation_id) end)

  @impl true
  def handle_cast({:observed_usage, usage}, state), do: {:noreply, %{state | observed: usage}}

  defp offer_command(state, %{reservation_id: id, resources: resources, expires_at: expires_at}) do
    reserved = Ledger.usage(state.ledger)

    used = %{
      ram_bytes: reserved.ram_bytes + state.observed.ram_bytes,
      vcpus: reserved.vcpus + state.observed.vcpus
    }

    if used.ram_bytes + resources.ram_bytes <= state.config.ram_bytes and
         used.vcpus + resources.vcpus <= state.config.vcpus do
      Ledger.hold(state.ledger, id, resources, expires_at)
    else
      {:error, Error.new(:conflict, "insufficient local capacity")}
    end
  end

  defp reply_once(state, key, action) do
    case Map.fetch(state.commands, key) do
      {:ok, result} ->
        {:reply, result, state}

      :error ->
        result = if is_function(action, 0), do: action.(), else: action
        {:reply, result, %{state | commands: Map.put(state.commands, key, result)}}
    end
  end
end
