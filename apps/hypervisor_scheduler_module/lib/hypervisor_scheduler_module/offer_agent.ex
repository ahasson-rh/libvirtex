defmodule HypervisorSchedulerModule.OfferAgent do
  @moduledoc "Watches shared scheduling requests and publishes locally-held HSM offers."
  use GenServer

  alias HypervisorSchedulerModule.Scheduler
  alias LibvirtexCluster.Registry

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options, name: Keyword.get(options, :name, __MODULE__))

  @impl true
  def init(options) do
    registry = Keyword.fetch!(options, :registry)
    :ok = Registry.watch(registry)
    {:ok, Map.new(options)}
  end

  @impl true
  def handle_info({:libvirtex_cluster, {:published, request}}, state) do
    key = {request.vm_request_id, request.generation}
    reservation_id = "#{request.vm_request_id}:#{request.generation}:#{state.hsm_id}"

    command = %{
      idempotency_key: "offer:" <> reservation_id,
      reservation_id: reservation_id,
      resources: request.resources,
      expires_at: request.offer_deadline
    }

    case Scheduler.offer(state.scheduler, command) do
      {:ok, _} ->
        offer = %{
          hsm_id: state.hsm_id,
          request_generation: request.generation,
          reservation_id: reservation_id,
          expires_at: request.offer_deadline,
          resources: request.resources
        }

        _ = Registry.offer(state.registry, key, offer)

      {:error, _} ->
        :ok
    end

    {:noreply, state}
  end
end
