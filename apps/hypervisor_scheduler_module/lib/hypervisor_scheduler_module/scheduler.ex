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
  def ensure_vm(server, key, record), do: GenServer.call(server, {:ensure_vm, key, record})

  def ensure_command(server, key, command),
    do: GenServer.call(server, {:ensure_command, key, command})

  def delete_vm(server, key, record), do: GenServer.call(server, {:delete_vm, key, record})
  def reconcile_vm(server, key, record), do: GenServer.call(server, {:reconcile_vm, key, record})

  @impl true
  def init(options) do
    {:ok,
     %{
       config: Keyword.fetch!(options, :config),
       ledger: Keyword.fetch!(options, :ledger),
       store: Keyword.fetch!(options, :store),
       command_store: Keyword.fetch!(options, :command_store),
       agent_supervisor: Keyword.fetch!(options, :agent_supervisor),
       adapter: Keyword.fetch!(options, :adapter),
       reporter: Keyword.get(options, :reporter),
       offer_authority: Keyword.get(options, :offer_authority),
       observed: %{ram_bytes: 0, vcpus: 0}
     }}
  end

  @impl true
  def handle_call(:register, _from, state),
    do:
      reply_once(
        state,
        {:register, state.config.host_id},
        %{host_id: state.config.host_id},
        {:ok, %{host_id: state.config.host_id, node_name: state.config.node_name}}
      )

  def handle_call({:offer, command}, _from, state) do
    with :ok <- offers_permitted?(state) do
      reply_once(state, {:offer, command.idempotency_key}, command, fn ->
        offer_command(state, command)
      end)
    else
      {:error, error} -> {:reply, {:error, error}, state}
    end
  end

  def handle_call({:commit, key, reservation_id}, _from, state),
    do:
      reply_once(state, {:commit, key}, %{reservation_id: reservation_id}, fn ->
        Ledger.commit(state.ledger, reservation_id)
      end)

  def handle_call({:release, key, reservation_id}, _from, state),
    do:
      reply_once(state, {:release, key}, %{reservation_id: reservation_id}, fn ->
        Ledger.release(state.ledger, reservation_id)
      end)

  def handle_call({:ensure_vm, key, record}, _from, state),
    do:
      reply_once(state, {:ensure_vm, key}, record, fn ->
        ensure_record(state, %{record | desired: :running})
      end)

  def handle_call({:ensure_command, key, command}, _from, state) do
    with {:ok, command} <- LibvirtexCore.Domain.EnsureVMCommand.new(command) do
      record = %{
        vm_id: command.vm_id,
        generation: command.generation,
        desired: command.desired,
        domain_spec: command.domain_spec,
        reservation_id: command.reservation_id,
        lease_ref: command.lease_ref
      }

      reply_once(state, {:ensure_vm, key}, record, fn -> ensure_record(state, record) end)
    else
      {:error, error} -> {:reply, {:error, error}, state}
    end
  end

  def handle_call({:delete_vm, key, record}, _from, state),
    do:
      reply_once(state, {:delete_vm, key}, record, fn ->
        with :ok <- ensure_record(state, %{record | desired: :absent}),
             :ok <- HypervisorSchedulerModule.VMStore.delete(state.store, record.vm_id),
             :ok <-
               HypervisorSchedulerModule.AgentSupervisor.stop(
                 state.agent_supervisor,
                 record.vm_id
               ),
             do: :ok
      end)

  def handle_call({:reconcile_vm, key, record}, _from, state),
    do: reply_once(state, {:reconcile_vm, key}, record, fn -> ensure_record(state, record) end)

  @impl true
  def handle_cast({:observed_usage, usage}, state) do
    state = %{state | observed: usage}
    report(state, %{type: :observed_usage_changed, usage: usage})
    {:noreply, state}
  end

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

  defp offers_permitted?(%{offer_authority: nil}), do: :ok

  defp offers_permitted?(%{offer_authority: authority}) when is_function(authority, 0) do
    if authority.(),
      do: :ok,
      else: {:error, Error.new(:unavailable, "registry election authority is unavailable")}
  end

  defp ensure_record(state, record) do
    with :ok <- HypervisorSchedulerModule.VMStore.put(state.store, record),
         {:ok, agent} <-
           HypervisorSchedulerModule.AgentSupervisor.ensure(
             state.agent_supervisor,
             record,
             state.adapter
           ) do
      HypervisorSchedulerModule.VMAgent.reconcile(agent, record)
    end
  end

  defp reply_once(state, key, command, action) do
    case HypervisorSchedulerModule.CommandStore.fetch(state.command_store, key, command) do
      {:ok, result} ->
        {:reply, result, state}

      :new ->
        result = if is_function(action, 0), do: action.(), else: action

        case HypervisorSchedulerModule.CommandStore.put(state.command_store, key, command, result) do
          {:ok, saved_result} ->
            report(state, %{type: :command_result, command: key, result: saved_result})
            {:reply, saved_result, state}

          {:error, error} ->
            {:reply, {:error, error}, state}
        end

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  defp report(%{reporter: nil}, _event), do: :ok
  defp report(state, event), do: HypervisorSchedulerModule.Reporter.report(state.reporter, event)
end
