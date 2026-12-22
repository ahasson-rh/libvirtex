defmodule HypervisorSchedulerModule.ObserverTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.{Config, Ledger, Observer, Reporter, Scheduler, VMStore}

  defmodule FailingAdapter do
    def observe, do: {:error, :unavailable}
  end

  defmodule Adapter do
    def observe, do: :persistent_term.get({__MODULE__, :domains})
  end

  defmodule DriftAdapter do
    def observe, do: {:ok, []}

    def ensure_vm(vm_id, generation, _metadata),
      do: send(:persistent_term.get({__MODULE__, :test_pid}), {:ensured, vm_id, generation})

    def delete_vm(_, _), do: :ok
  end

  test "reports failed observations without stopping the observer" do
    reporter = String.to_atom("observer_reporter_#{System.unique_integer([:positive])}")
    observer = String.to_atom("observer_#{System.unique_integer([:positive])}")
    test_pid = self()

    {:ok, _} =
      Reporter.start_link(
        name: reporter,
        sink: &send(test_pid, {:report, &1}),
        snapshot: fn -> %{} end
      )

    assert {:ok, pid} =
             Observer.start_link(
               name: observer,
               adapter: FailingAdapter,
               store: :unused,
               scheduler: :unused,
               reporter: reporter,
               interval: 60_000
             )

    assert_receive {:report, %{type: :observation_failed, reason: :unavailable}}
    assert Process.alive?(pid)
  end

  test "persists managed observations and reports unmanaged domains" do
    state_dir = Path.join(System.tmp_dir!(), "hsm-observer-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)
    suffix = System.unique_integer([:positive])
    ledger = String.to_atom("observer_ledger_#{suffix}")
    store = String.to_atom("observer_store_#{suffix}")
    commands = String.to_atom("observer_commands_#{suffix}")
    scheduler = String.to_atom("observer_scheduler_#{suffix}")
    reporter = String.to_atom("observer_reporter_#{suffix}")
    observer = String.to_atom("observer_#{suffix}")
    test_pid = self()

    {:ok, config} =
      Config.new(%{
        host_id: "hv",
        ram_bytes: 100,
        vcpus: 4,
        ipam_subnet_id: "subnet",
        libvirt_socket: "socket",
        state_dir: state_dir,
        ccm_endpoint: "ccm",
        node_name: "node"
      })

    {:ok, _} = Ledger.start_link(name: ledger, state_dir: state_dir)
    {:ok, _} = VMStore.start_link(name: store, state_dir: state_dir)

    {:ok, _} =
      HypervisorSchedulerModule.CommandStore.start_link(name: commands, state_dir: state_dir)

    {:ok, _} =
      Reporter.start_link(
        name: reporter,
        sink: &send(test_pid, {:report, &1}),
        snapshot: fn -> %{} end
      )

    {:ok, _} =
      Scheduler.start_link(
        name: scheduler,
        config: config,
        ledger: ledger,
        store: store,
        command_store: commands,
        agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
        adapter: FailingAdapter,
        reporter: reporter
      )

    assert :ok = VMStore.put(store, %{vm_id: "vm-1", generation: 1, desired: :running})

    domains = [
      %{
        managed?: true,
        vm_id: "vm-1",
        generation: 1,
        domain: "vm-1",
        state: "running",
        resources: %{ram_bytes: 30, vcpus: 1}
      },
      %{
        managed?: false,
        domain: "legacy",
        state: "running",
        resources: %{ram_bytes: 40, vcpus: 2}
      }
    ]

    :persistent_term.put({Adapter, :domains}, {:ok, domains})

    {:ok, _} =
      Observer.start_link(
        name: observer,
        adapter: Adapter,
        store: store,
        scheduler: scheduler,
        reporter: reporter,
        interval: 60_000
      )

    assert_receive {:report, %{type: :observed_domains, domains: ^domains}}
    assert [%{observed: %{domain: "vm-1", state: "running"}}] = VMStore.all(store)
  end

  test "reconciles a missing managed domain without touching unmanaged domains" do
    state_dir = Path.join(System.tmp_dir!(), "hsm-drift-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)
    suffix = System.unique_integer([:positive])
    ledger = String.to_atom("drift_ledger_#{suffix}")
    store = String.to_atom("drift_store_#{suffix}")
    commands = String.to_atom("drift_commands_#{suffix}")
    scheduler = String.to_atom("drift_scheduler_#{suffix}")
    reporter = String.to_atom("drift_reporter_#{suffix}")
    observer = String.to_atom("drift_observer_#{suffix}")
    test_pid = self()
    :persistent_term.put({DriftAdapter, :test_pid}, test_pid)

    {:ok, config} =
      Config.new(%{
        host_id: "hv",
        ram_bytes: 100,
        vcpus: 4,
        ipam_subnet_id: "subnet",
        libvirt_socket: "socket",
        state_dir: state_dir,
        ccm_endpoint: "ccm",
        node_name: "node"
      })

    {:ok, _} = Ledger.start_link(name: ledger, state_dir: state_dir)
    {:ok, _} = VMStore.start_link(name: store, state_dir: state_dir)

    {:ok, _} =
      HypervisorSchedulerModule.CommandStore.start_link(name: commands, state_dir: state_dir)

    {:ok, _} = Reporter.start_link(name: reporter, sink: fn _ -> :ok end, snapshot: fn -> %{} end)

    {:ok, _} =
      Scheduler.start_link(
        name: scheduler,
        config: config,
        ledger: ledger,
        store: store,
        command_store: commands,
        agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
        adapter: DriftAdapter,
        reporter: reporter
      )

    record = %{
      vm_id: "drift-vm-#{suffix}",
      generation: 1,
      desired: :running,
      domain_spec: domain_spec()
    }

    vm_id = record.vm_id

    assert :ok = VMStore.put(store, record)

    {:ok, _} =
      Observer.start_link(
        name: observer,
        adapter: DriftAdapter,
        store: store,
        scheduler: scheduler,
        reporter: reporter,
        interval: 60_000
      )

    assert_receive {:ensured, ^vm_id, 1}
  end

  defp domain_spec do
    %{
      uuid: "f9dd1161-04a5-4c9e-b840-9a4783986b03",
      ram_bytes: 1_073_741_824,
      vcpus: 2,
      disk_path: "/var/lib/libvirtex/vm.qcow2",
      bridge: "br0",
      mac_address: "52:54:00:00:00:01"
    }
  end
end
