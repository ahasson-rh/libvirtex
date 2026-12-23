defmodule LibvirtexCluster.RegistryTest do
  use ExUnit.Case, async: false

  alias LibvirtexCluster.{Config, Registry}

  setup_all do
    directory =
      Path.join(System.tmp_dir!(), "libvirtex-cluster-#{System.unique_integer([:positive])}")

    {:ok, config} =
      Config.new(%{
        role: :ccm,
        mnesia_dir: directory,
        bootstrap?: true,
        inventory: %{"hsm-1" => %{address: "10.0.0.10"}},
        registration_tokens: %{"hsm-1" => "registration-secret"}
      })

    {:ok, registry} = Registry.start_link(name: :phase_three_registry, config: config)
    on_exit(fn -> if Process.alive?(registry), do: GenServer.stop(registry) end)
    %{registry: registry}
  end

  test "publishes, watches, offers, and elects exactly once", %{registry: registry} do
    request = %{vm_request_id: "request-1", generation: 1, state: :open}
    key = {"request-1", 1}
    offer = %{hsm_id: "hsm-1", reservation_id: "reservation-1"}

    assert :ok = Registry.watch(registry)
    assert :ok = Registry.publish(registry, request)
    assert_receive {:libvirtex_cluster, {:published, ^request}}
    assert :ok = Registry.offer(registry, key, offer)
    assert {:ok, [^offer]} = Registry.offers(registry, key)
    assert {:ok, elected} = Registry.elect(registry, key, "hsm-1")
    assert elected.state == :elected
    assert elected.elected_hsm_id == "hsm-1"
    assert {:error, %{category: :conflict}} = Registry.elect(registry, key, "hsm-1")
    assert {:ok, ^elected} = Registry.get(registry, :scheduling_requests, key)
  end

  test "accepts delayed duplicates but rejects conflicting duplicate offers", %{
    registry: registry
  } do
    key = {"duplicate-request", 1}
    offer = %{hsm_id: "hsm-1", reservation_id: "reservation-duplicate"}

    assert :ok = Registry.offer(registry, key, offer)
    assert :ok = Registry.offer(registry, key, offer)

    assert {:error, %{category: :conflict}} =
             Registry.offer(registry, key, %{offer | reservation_id: "different-reservation"})
  end

  test "rejects stale hypervisor reports by monotonic sequence", %{registry: registry} do
    fresh = %{hsm_id: "hsm-stale", sequence: 3, observed_state: :running}

    assert :ok = Registry.report(registry, fresh)

    assert {:error, %{category: :conflict}} =
             Registry.report(registry, %{
               hsm_id: "hsm-stale",
               sequence: 2,
               observed_state: :unknown
             })

    assert {:ok, ^fresh} = Registry.get(registry, :hypervisor_reports, "hsm-stale")
  end

  test "retains registry state across a registry process restart" do
    name = String.to_atom("restarted_registry_#{System.unique_integer([:positive])}")
    {:ok, config} = Config.new(%{role: :ccm, mnesia_dir: registry_dir()})
    {:ok, registry} = Registry.start_link(name: name, config: config)
    request = %{vm_request_id: "restart-request", generation: 1, state: :open}
    key = {"restart-request", 1}

    assert :ok = Registry.publish(registry, request)
    :ok = GenServer.stop(registry)
    assert {:ok, restarted_registry} = Registry.start_link(name: name, config: config)
    assert {:ok, ^request} = Registry.get(restarted_registry, :scheduling_requests, key)

    GenServer.stop(restarted_registry)
  end

  test "requires inventory authentication and a full reconciliation before schedulability", %{
    registry: registry
  } do
    assert {:error, %{category: :authentication}} =
             Registry.register(registry, %{
               hsm_id: "hsm-1",
               token: "wrong",
               reconciled: true,
               full_state: %{}
             })

    assert {:error, %{category: :authentication}} =
             Registry.register(registry, %{
               hsm_id: "hsm-1",
               token: "registration-secret",
               reconciled: false,
               full_state: %{}
             })

    assert :ok =
             Registry.register(registry, %{
               hsm_id: "hsm-1",
               token: "registration-secret",
               reconciled: true,
               full_state: %{vms: []}
             })

    assert {:ok, report} = Registry.get(registry, :hypervisor_reports, "hsm-1")
    assert report.schedulable
    refute Map.has_key?(report, :token)
  end

  test "allows offers only when this CCM registry is available", %{registry: registry} do
    assert Registry.offers_permitted?(registry)
  end

  test "stores every supported registry record without exposing raw tables", %{registry: registry} do
    assert :ok = Registry.place(registry, %{vm_request_id: "request-placement"})
    assert :ok = Registry.record_vm(registry, %{vm_request_id: "request-vm"})
    assert :ok = Registry.claim_topology(registry, %{id: "claim-1"})
    assert :ok = Registry.report(registry, %{hsm_id: "hsm-report"})
    assert {:ok, %{}} = Registry.get(registry, :placements, "request-placement")
    assert {:ok, %{}} = Registry.get(registry, :vm_records, "request-vm")
    assert {:ok, %{}} = Registry.get(registry, :topology_claims, "claim-1")
    assert {:ok, %{}} = Registry.get(registry, :hypervisor_reports, "hsm-report")
    assert :not_found = Registry.get(registry, :offers, :missing)
    assert {:error, %{category: :validation}} = Registry.get(registry, :internal_table, :missing)
  end

  test "an HSM cannot elect and stops offers without an authority" do
    {:ok, hsm_config} = Config.new(%{role: :hsm, mnesia_dir: registry_dir()})
    {:ok, hsm_registry} = Registry.start_link(name: :hsm_phase_three_registry, config: hsm_config)
    on_exit(fn -> if Process.alive?(hsm_registry), do: GenServer.stop(hsm_registry) end)

    assert false == Registry.offers_permitted?(hsm_registry)

    assert {:error, %{category: :authentication}} =
             Registry.elect(hsm_registry, {"request", 1}, "hsm-1")
  end

  defp registry_dir do
    Application.get_env(:mnesia, :dir) |> List.to_string()
  end
end
