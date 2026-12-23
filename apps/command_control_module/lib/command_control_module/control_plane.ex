defmodule CommandControlModule.ControlPlane do
  @moduledoc """
  Idempotent CCM API facade and restart-safe workflow handoff coordinator.

  Durable callers persist the returned request and operation records with the
  `Persistence` schemas. This process deliberately keeps no external command
  result without its idempotency key, so a recovered worker can replay safely.
  """
  use GenServer

  alias CommandControlModule.Scheduling
  alias LibvirtexCore.{Error, VMLifecycle}
  alias LibvirtexCore.Domain.{Operation, VMRequest}
  alias LibvirtexCluster.Registry

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  def create_vm(server \\ __MODULE__, attributes),
    do: GenServer.call(server, {:create, attributes})

  def get_vm(server \\ __MODULE__, id), do: GenServer.call(server, {:get, id})
  def delete_vm(server \\ __MODULE__, id, key), do: GenServer.call(server, {:delete, id, key})

  def publish(server \\ __MODULE__, id, deadline),
    do: GenServer.call(server, {:publish, id, deadline})

  def elect(server \\ __MODULE__, id, deadline),
    do: GenServer.call(server, {:elect, id, deadline})

  def operations(server \\ __MODULE__, id), do: GenServer.call(server, {:operations, id})

  @impl true
  def init(options),
    do:
      {:ok,
       %{
         registry: Keyword.fetch!(options, :registry),
         workflow: Keyword.get(options, :workflow),
         requests: %{},
         placements: %{},
         keys: %{},
         operations: %{}
       }}

  @impl true
  def handle_call({:create, attributes}, _from, state) do
    key = Map.get(attributes, :idempotency_key)

    case state.keys[key] do
      nil ->
        attributes = Map.put_new(attributes, :id, Ecto.UUID.generate())

        case VMRequest.new(attributes) do
          {:ok, request} ->
            operation = operation(request.id, key <> ":create", :create, :completed)

            state =
              state
              |> put_in([:requests, request.id], %{request: request, generation: 1})
              |> put_in([:keys, key], request.id)
              |> add_operation(request.id, operation)

            {:reply, {:ok, request}, state}

          {:error, error} ->
            {:reply, {:error, error}, state}
        end

      id ->
        {:reply, {:ok, state.requests[id].request}, state}
    end
  end

  def handle_call({:get, id}, _from, state) do
    reply =
      case get_request(state, id) do
        {:ok, entry} -> {:ok, entry.request}
        error -> error
      end

    {:reply, reply, state}
  end

  def handle_call({:delete, id, key}, _from, state) do
    case get_request(state, id) do
      {:ok, %{request: %{lifecycle_state: :absent} = request}} ->
        if state.keys[key] == id do
          {:reply, {:ok, request}, state}
        else
          {:reply, {:error, Error.new(:conflict, "VM is already absent")}, state}
        end

      {:ok, entry} ->
        with :ok <- delete_key_available?(state, id, key),
             {:ok, request} <- execute_delete(state, id, entry.request) do
          state =
            state
            |> put_in([:requests, id, :request], request)
            |> put_in([:keys, key], id)
            |> add_operation(id, operation(id, key, :delete, :completed))

          {:reply, {:ok, request}, state}
        else
          {:error, error} -> {:reply, {:error, error}, state}
        end

      {:error, error} ->
        {:reply, {:error, error}, state}
    end
  end

  def handle_call({:publish, id, deadline}, _from, state) do
    with {:ok, entry} <- get_request(state, id),
         {:ok, request} <- VMLifecycle.transition(entry.request, :placing),
         :ok <-
           Registry.publish(state.registry, %{
             vm_request_id: id,
             generation: entry.generation,
             state: :open,
             offer_deadline: deadline,
             resources: %{ram_bytes: entry.request.ram_bytes, vcpus: entry.request.vcpus}
           }) do
      state =
        state
        |> put_in([:requests, id, :request], request)
        |> add_operation(
          id,
          operation(id, "#{id}:#{entry.generation}:publish", :publish, :completed)
        )

      {:reply, {:ok, request}, state}
    else
      {:error, error} -> {:reply, {:error, error}, state}
    end
  end

  def handle_call({:elect, id, deadline}, _from, state) do
    with {:ok, entry} <- get_request(state, id),
         {:ok, offers} <- Scheduling.collect(state.registry, {id, entry.generation}, deadline),
         {:ok, elected} <- Scheduling.elect(state.registry, {id, entry.generation}, offers),
         {:ok, request} <- VMLifecycle.transition(entry.request, :reserved),
         {:ok, request, placement} <-
           provision(
             state.workflow,
             request,
             Map.put(
               elected,
               :losing_offers,
               Enum.reject(offers, &(&1.hsm_id == elected.elected_hsm_id))
             )
           ) do
      state =
        state
        |> put_in([:requests, id, :request], request)
        |> put_placement(id, placement)
        |> add_operation(
          id,
          operation(id, "#{id}:#{entry.generation}:elect", :election, :completed)
        )

      {:reply, {:ok, elected}, state}
    else
      {:error, error} -> {:reply, {:error, error}, state}
    end
  end

  def handle_call({:operations, id}, _from, state),
    do: {:reply, Map.get(state.operations, id, []), state}

  defp get_request(state, id) do
    case Map.fetch(state.requests, id) do
      {:ok, request} -> {:ok, request}
      :error -> {:error, Error.new(:validation, "unknown VM request")}
    end
  end

  defp delete_key_available?(state, id, key),
    do:
      if(state.keys[key] in [nil, id],
        do: :ok,
        else: {:error, Error.new(:conflict, "idempotency key belongs to another VM")}
      )

  defp operation(_id, key, step, state),
    do: %Operation{id: Ecto.UUID.generate(), idempotency_key: key, step: step, state: state}

  defp add_operation(state, id, operation),
    do: update_in(state.operations[id], fn operations -> [operation | operations || []] end)

  defp provision(nil, request, _elected), do: {:ok, request, nil}

  defp provision(workflow, request, elected) do
    case CommandControlModule.Workflow.provision(workflow, request, elected) do
      {:ok, %{request: request, lease: lease}} ->
        placement = %{
          hypervisor_id: elected.elected_hsm_id,
          generation: elected.generation,
          reservation_id: elected.elected_offer.reservation_id,
          lease_ref: lease.provider_ref
        }

        {:ok, request, placement}

      {:error, error} ->
        {:error, error}
    end
  end

  defp put_placement(state, _id, nil), do: state
  defp put_placement(state, id, placement), do: put_in(state.placements[id], placement)

  defp execute_delete(%{workflow: nil}, _id, request) do
    with {:ok, request} <- VMLifecycle.transition(request, :deleting),
         {:ok, request} <- VMLifecycle.transition(request, :absent),
         do: {:ok, request}
  end

  defp execute_delete(%{workflow: workflow, placements: placements}, id, request) do
    case Map.fetch(placements, id) do
      {:ok, placement} -> CommandControlModule.Workflow.delete(workflow, request, placement)
      :error -> {:error, Error.new(:conflict, "VM placement is unavailable for deletion")}
    end
  end
end
