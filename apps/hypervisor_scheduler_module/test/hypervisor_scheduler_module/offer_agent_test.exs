defmodule HypervisorSchedulerModule.OfferAgentTest do
  use ExUnit.Case, async: false

  alias HypervisorSchedulerModule.OfferAgent
  alias LibvirtexCluster.{Config, Registry}

  defmodule SchedulerStub do
    use GenServer

    def start_link(options), do: GenServer.start_link(__MODULE__, options, name: options[:name])

    @impl true
    def init(options), do: {:ok, %{result: options[:result], test_pid: options[:test_pid]}}

    @impl true
    def handle_call({:offer, command}, _from, state) do
      send(state.test_pid, {:scheduler_offer, command})
      {:reply, state.result, state}
    end
  end

  setup do
    directory =
      Path.join(System.tmp_dir!(), "offer-agent-#{System.unique_integer([:positive])}")

    {:ok, config} = Config.new(%{role: :ccm, mnesia_dir: directory, bootstrap?: true})
    registry_name = String.to_atom("offer_registry_#{System.unique_integer([:positive])}")
    scheduler_name = String.to_atom("offer_scheduler_#{System.unique_integer([:positive])}")
    agent_name = String.to_atom("offer_agent_#{System.unique_integer([:positive])}")

    {:ok, registry} = Registry.start_link(name: registry_name, config: config)
    :ok = Registry.watch(registry)

    on_exit(fn -> if Process.alive?(registry), do: GenServer.stop(registry) end)

    %{
      agent: agent_name,
      registry: registry,
      scheduler: scheduler_name
    }
  end

  test "holds locally and publishes an expiring offer for a scheduling request", context do
    {:ok, _scheduler} =
      SchedulerStub.start_link(
        name: context.scheduler,
        result: {:ok, %{id: "reservation-1"}},
        test_pid: self()
      )

    {:ok, _agent} =
      OfferAgent.start_link(
        name: context.agent,
        registry: context.registry,
        scheduler: context.scheduler,
        hsm_id: "hsm-1"
      )

    request = request("request-1", 1)
    assert :ok = Registry.publish(context.registry, request)

    assert_receive {:scheduler_offer,
                    %{
                      idempotency_key: "offer:request-1:1:hsm-1",
                      reservation_id: "request-1:1:hsm-1",
                      resources: %{ram_bytes: 1024, vcpus: 1}
                    }}

    assert_receive {:libvirtex_cluster,
                    {:offered,
                     %{
                       hsm_id: "hsm-1",
                       reservation_id: "request-1:1:hsm-1",
                       expires_at: expires_at
                     }}}

    assert expires_at == request.offer_deadline
  end

  test "does not publish when local admission rejects the offer", context do
    {:ok, _scheduler} =
      SchedulerStub.start_link(
        name: context.scheduler,
        result: {:error, :capacity_exhausted},
        test_pid: self()
      )

    {:ok, _agent} =
      OfferAgent.start_link(
        name: context.agent,
        registry: context.registry,
        scheduler: context.scheduler,
        hsm_id: "hsm-1"
      )

    assert :ok = Registry.publish(context.registry, request("request-2", 1))
    assert_receive {:scheduler_offer, _}
    refute_receive {:libvirtex_cluster, {:offered, _}}
    assert {:ok, []} = Registry.offers(context.registry, {"request-2", 1})
  end

  defp request(id, generation) do
    %{
      vm_request_id: id,
      generation: generation,
      state: :open,
      offer_deadline: DateTime.add(DateTime.utc_now(), 30, :second),
      resources: %{ram_bytes: 1024, vcpus: 1}
    }
  end
end
