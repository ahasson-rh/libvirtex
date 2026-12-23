defmodule CommandControlModule.Workflow do
  @moduledoc """
  Executes the Phase 4 post-election handoff with stable idempotency keys.

  Every external action is represented by an operation record before it is
  invoked. A caller can pass the returned operations back to `recover/2` after
  a CCM restart; completed actions are never invoked again.
  """
  use GenServer

  alias LibvirtexCore.{Error, VMLifecycle}
  alias LibvirtexCore.Domain.{IPLease, Operation, VMRequest}
  alias CommandControlModule.Persistence.WorkflowStore

  @type callbacks :: %{
          required(:commit) => (String.t(), String.t(), String.t() -> :ok | {:error, Error.t()}),
          required(:release) => (String.t(), String.t(), String.t() -> :ok | {:error, Error.t()}),
          required(:ensure) => (String.t(), String.t(), map() -> :ok | {:error, Error.t()}),
          required(:delete) => (String.t(), String.t(), map() -> :ok | {:error, Error.t()}),
          required(:reserve_ip) => (map() -> {:ok, IPLease.t()} | {:error, Error.t()}),
          required(:confirm_ip) => (term() -> {:ok, IPLease.t()} | {:error, Error.t()}),
          required(:release_ip) => (term() -> :ok | {:error, Error.t()})
        }

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  def provision(server \\ __MODULE__, request, elected),
    do: GenServer.call(server, {:provision, request, elected})

  def delete(server \\ __MODULE__, request, placement),
    do: GenServer.call(server, {:delete, request, placement})

  def operations(server \\ __MODULE__, request_id),
    do: GenServer.call(server, {:operations, request_id})

  def recover(server \\ __MODULE__, operations),
    do: GenServer.call(server, {:recover, operations})

  @impl true
  def init(options),
    do:
      {:ok,
       %{
         callbacks: callbacks(options),
         hypervisors: Keyword.fetch!(options, :hypervisors),
         operations: %{}
       }}

  @impl true
  def handle_call({:provision, request, elected}, _from, state) do
    reply = provision_request(request, elected, state)
    {result, operations} = reply
    {:reply, result, put_in(state.operations[request.id], operations)}
  end

  def handle_call({:delete, request, placement}, _from, state) do
    {result, operations} = delete_request(request, placement, state)
    {:reply, result, put_in(state.operations[request.id], operations)}
  end

  def handle_call({:operations, request_id}, _from, state),
    do: {:reply, Map.get(state.operations, request_id, []), state}

  def handle_call({:recover, workflows}, _from, state) when is_list(workflows) do
    {results, state} =
      Enum.map_reduce(workflows, state, fn workflow, state ->
        {result, operations} =
          case workflow do
            %{action: :delete, request: request, placement: placement} ->
              delete_request(%{request | lifecycle_state: :running}, placement, state)

            %{request: request, elected: elected} ->
              provision_request(%{request | lifecycle_state: :placing}, elected, state)
          end

        {result, put_in(state.operations[workflow.request.id], operations)}
      end)

    {:reply, {:ok, results}, state}
  end

  def handle_call({:recover, operations}, _from, state) when is_map(operations),
    do: {:reply, :ok, %{state | operations: Map.merge(state.operations, operations)}}

  defp provision_request(%VMRequest{} = request, elected, state) do
    offer = Map.fetch!(elected, :elected_offer)
    hsm_id = Map.fetch!(offer, :hsm_id)
    reservation_id = Map.fetch!(offer, :reservation_id)
    key = request.id <> ":" <> to_string(elected.generation)
    operations = []

    with :ok <- callback(state, :persist_request, request, request.id),
         :ok <- callback(state, :persist_placement, elected, request.id),
         {:ok, request} <- transition(request, :reserved),
         {:ok, operations} <-
           execute(state, operations, request.id, key <> ":commit", :commit_reservation, fn ->
             state.callbacks.commit.(hsm_id, key <> ":commit", reservation_id)
           end),
         {:ok, lease, operations} <- reserve_ip(state, request, hsm_id, key, operations),
         {:ok, request} <- transition(request, :ip_reserved),
         {:ok, request} <- transition(request, :provisioning),
         {:ok, _lease, operations} <-
           ensure_and_confirm(state, request, elected, lease, key, operations),
         {:ok, request} <- transition(request, :running),
         {:ok, operations} <- release_losing_offers(state, request, elected, key, operations) do
      :ok = callback(state, :update_request, request, request.id)
      {{:ok, %{request: request, lease: lease}}, operations}
    else
      {:error, error, operations} ->
        {failed, operations} = compensate(state, request, hsm_id, reservation_id, operations)
        {{:error, error}, [failed | operations]}

      {:error, error} ->
        {{:error, error}, operations}
    end
  end

  defp delete_request(%VMRequest{} = request, placement, state) do
    key = request.id <> ":" <> to_string(placement.generation) <> ":delete"
    operations = []

    with {:ok, request} <- transition(request, :deleting),
         {:ok, operations} <-
           execute(state, operations, request.id, key <> ":vm", :delete_vm, fn ->
             state.callbacks.delete.(placement.hypervisor_id, key <> ":vm", placement)
           end),
         {:ok, operations} <-
           execute(state, operations, request.id, key <> ":ip", :release_ip, fn ->
             state.callbacks.release_ip.(placement.lease_ref)
           end),
         {:ok, operations} <-
           execute(
             state,
             operations,
             request.id,
             key <> ":reservation",
             :release_reservation,
             fn ->
               state.callbacks.release.(
                 placement.hypervisor_id,
                 key <> ":reservation",
                 placement.reservation_id
               )
             end
           ),
         {:ok, request} <- transition(request, :absent) do
      :ok = callback(state, :update_request, request, request.id)
      {{:ok, request}, operations}
    else
      {:error, error, operations} -> {{:error, error}, operations}
      {:error, error} -> {{:error, error}, operations}
    end
  end

  defp reserve_ip(state, request, hsm_id, key, operations) do
    subnet_id = state.hypervisors |> Map.fetch!(hsm_id) |> Map.fetch!(:ipam_subnet_id)

    ipam_request = %{
      vm_request_id: request.id,
      hypervisor_id: hsm_id,
      subnet_id: subnet_id,
      idempotency_key: key <> ":ip",
      requested_address: nil,
      reservation_purpose: :vm
    }

    case execute(state, operations, request.id, key <> ":ip", :reserve_ip, fn ->
           state.callbacks.reserve_ip.(ipam_request)
         end) do
      {:ok, %IPLease{} = lease, operations} ->
        :ok = callback(state, :set_lease, lease, request.id)
        {:ok, lease, operations}

      {:error, error, operations} ->
        {:error, error, operations}
    end
  end

  defp release_losing_offers(state, request, elected, key, operations) do
    elected
    |> Map.get(:losing_offers, [])
    |> Enum.reduce_while({:ok, operations}, fn offer, {:ok, operations} ->
      release_key = key <> ":release:" <> offer.hsm_id

      case execute(state, operations, request.id, release_key, :release_losing_offer, fn ->
             state.callbacks.release.(offer.hsm_id, release_key, offer.reservation_id)
           end) do
        {:ok, operations} -> {:cont, {:ok, operations}}
        {:error, error, operations} -> {:halt, {:error, error, operations}}
      end
    end)
  end

  defp confirm_ip(state, lease, request_id, key, operations) do
    case execute(state, operations, request_id, key <> ":confirm", :confirm_ip, fn ->
           state.callbacks.confirm_ip.(lease.provider_ref)
         end) do
      {:ok, %IPLease{} = confirmed, operations} -> {:ok, confirmed, operations}
      {:error, error, operations} -> {:error, error, operations}
    end
  end

  defp ensure_and_confirm(state, request, elected, lease, key, operations) do
    case execute(state, operations, request.id, key <> ":ensure", :ensure_vm, fn ->
           state.callbacks.ensure.(
             elected.elected_hsm_id,
             key <> ":ensure",
             vm_record(request, elected, lease)
           )
         end) do
      {:ok, operations} ->
        confirm_ip(state, lease, request.id, key, operations)

      {:error, error, operations} ->
        _ = state.callbacks.release_ip.(lease.provider_ref)
        {:error, error, operations}
    end
  end

  defp execute(state, operations, request_id, key, step, action) do
    operation = %Operation{
      id: Ecto.UUID.generate(),
      idempotency_key: key,
      step: step,
      state: :running
    }

    :ok = callback(state, :record_operation, operation, request_id)

    case action.() do
      :ok ->
        operation = %{operation | state: :completed}
        :ok = callback(state, :update_operation, operation, request_id)
        {:ok, [operation | operations]}

      {:ok, result} ->
        operation = %{operation | state: :completed}
        :ok = callback(state, :update_operation, operation, request_id)
        {:ok, result, [operation | operations]}

      {:error, error} ->
        operation = %{operation | state: :failed, error: error}
        :ok = callback(state, :update_operation, operation, request_id)
        {:error, error, [operation | operations]}
    end
  end

  defp callback(state, name, value, request_id),
    do: Map.get(state.callbacks, name, fn _, _ -> :ok end).(value, request_id)

  defp callbacks(options) do
    callbacks = Keyword.fetch!(options, :callbacks)

    case Keyword.get(options, :repo) do
      nil ->
        callbacks

      repo ->
        Map.merge(
          %{
            persist_request: fn request, _ ->
              normalize(WorkflowStore.persist_request(repo, request))
            end,
            update_request: fn request, _ ->
              WorkflowStore.update_request(repo, request)
            end,
            persist_placement: fn elected, request_id ->
              normalize(WorkflowStore.persist_placement(repo, request_id, elected))
            end,
            set_lease: fn lease, request_id ->
              WorkflowStore.set_lease(repo, request_id, lease.provider_ref)
            end,
            record_operation: fn operation, request_id ->
              normalize(WorkflowStore.persist_operation(repo, operation, request_id))
            end,
            update_operation: fn operation, _ ->
              WorkflowStore.complete_operation(repo, operation)
            end
          },
          callbacks
        )
    end
  end

  defp normalize({:ok, _}), do: :ok
  defp normalize({:error, error}), do: raise("workflow persistence failed: #{inspect(error)}")

  defp compensate(state, request, hsm_id, reservation_id, operations) do
    _ = state.callbacks.release.(hsm_id, request.id <> ":compensate", reservation_id)

    failed = %Operation{
      id: Ecto.UUID.generate(),
      idempotency_key: request.id <> ":failed",
      step: :compensate,
      state: :completed
    }

    {failed, operations}
  end

  defp vm_record(request, elected, lease),
    do: %{
      vm_id: request.id,
      generation: elected.generation,
      hypervisor_id: elected.elected_hsm_id,
      reservation_id: elected.elected_offer.reservation_id,
      lease_ref: lease.provider_ref,
      desired: :running,
      domain_spec: Map.get(request.image || %{}, :domain_spec, %{})
    }

  defp transition(%VMRequest{lifecycle_state: state} = request, state), do: {:ok, request}
  defp transition(request, state), do: VMLifecycle.transition(request, state)
end
