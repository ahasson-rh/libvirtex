defmodule HypervisorSchedulerModule.SchedulerTest do
  use ExUnit.Case, async: false

  alias HypervisorSchedulerModule.{Config, Ledger, Scheduler}

  defmodule Adapter do
    def ensure_vm(_, _, _), do: :ok
    def delete_vm(_, _), do: :ok
  end

  setup do
    state_dir =
      Path.join(System.tmp_dir!(), "hsm-scheduler-#{System.unique_integer([:positive])}")

    File.rm_rf!(state_dir)

    ledger = String.to_atom("ledger_#{System.unique_integer([:positive])}")
    store = String.to_atom("store_#{System.unique_integer([:positive])}")
    command_store = String.to_atom("commands_#{System.unique_integer([:positive])}")
    scheduler = String.to_atom("scheduler_#{System.unique_integer([:positive])}")
    reporter = String.to_atom("scheduler_reporter_#{System.unique_integer([:positive])}")
    test_pid = self()

    {:ok, config} =
      Config.new(%{
        host_id: "hv-01",
        ram_bytes: 100,
        vcpus: 4,
        ipam_subnet_id: "subnet",
        libvirt_socket: "/run/libvirt.sock",
        state_dir: state_dir,
        ccm_endpoint: "https://ccm",
        node_name: "hsm-hv-01@example.test"
      })

    {:ok, _} = Ledger.start_link(name: ledger, state_dir: state_dir)
    {:ok, _} = HypervisorSchedulerModule.VMStore.start_link(name: store, state_dir: state_dir)

    {:ok, _} =
      HypervisorSchedulerModule.CommandStore.start_link(name: command_store, state_dir: state_dir)

    {:ok, _} =
      HypervisorSchedulerModule.Reporter.start_link(
        name: reporter,
        sink: &send(test_pid, {:report, &1}),
        snapshot: fn -> %{type: :heartbeat} end
      )

    {:ok, _} =
      Scheduler.start_link(
        name: scheduler,
        config: config,
        ledger: ledger,
        store: store,
        command_store: command_store,
        agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
        adapter: Adapter,
        reporter: reporter
      )

    %{
      scheduler: scheduler,
      state_dir: state_dir,
      config: config,
      ledger: ledger,
      store: store,
      command_store: command_store,
      reporter: reporter
    }
  end

  test "prevents overcommit and makes duplicate offers idempotent", %{scheduler: scheduler} do
    command = %{
      idempotency_key: "offer-1",
      reservation_id: "r1",
      resources: %{ram_bytes: 80, vcpus: 2},
      expires_at: System.system_time(:millisecond) + 60_000
    }

    assert {:ok, %{id: "r1"}} = Scheduler.offer(scheduler, command)
    assert {:ok, %{id: "r1"}} = Scheduler.offer(scheduler, command)

    assert {:error, _} =
             Scheduler.offer(scheduler, %{
               command
               | idempotency_key: "offer-2",
                 reservation_id: "r2",
                 resources: %{ram_bytes: 30, vcpus: 1}
             })
  end

  test "stops new offers when the registry election authority is unavailable", context do
    gated_scheduler = String.to_atom("gated_scheduler_#{System.unique_integer([:positive])}")

    {:ok, _} =
      Scheduler.start_link(
        name: gated_scheduler,
        config: context.config,
        ledger: context.ledger,
        store: context.store,
        command_store: context.command_store,
        agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
        adapter: Adapter,
        reporter: context.reporter,
        offer_authority: fn -> false end
      )

    assert {:error, %{category: :unavailable}} =
             Scheduler.offer(gated_scheduler, %{
               idempotency_key: "partitioned-offer",
               reservation_id: "partitioned-reservation",
               resources: %{ram_bytes: 1, vcpus: 1},
               expires_at: System.system_time(:millisecond) + 60_000
             })
  end

  test "registers and commits/releases idempotently", %{scheduler: scheduler} do
    assert {:ok, %{host_id: "hv-01"}} = Scheduler.register(scheduler)

    command = %{
      idempotency_key: "offer-3",
      reservation_id: "r3",
      resources: %{ram_bytes: 10, vcpus: 1},
      expires_at: System.system_time(:millisecond) + 60_000
    }

    assert {:ok, _} = Scheduler.offer(scheduler, command)
    assert {:ok, %{state: :committed}} = Scheduler.commit(scheduler, "commit-3", "r3")
    assert :ok = Scheduler.release(scheduler, "release-3", "r3")
  end

  test "rejects idempotency-key reuse with a different command", %{scheduler: scheduler} do
    expires_at = System.system_time(:millisecond) + 60_000

    assert {:ok, _} =
             Scheduler.offer(scheduler, %{
               idempotency_key: "reuse",
               reservation_id: "r1",
               resources: %{ram_bytes: 10, vcpus: 1},
               expires_at: expires_at
             })

    assert {:error, %{category: :conflict}} =
             Scheduler.offer(scheduler, %{
               idempotency_key: "reuse",
               reservation_id: "r2",
               resources: %{ram_bytes: 10, vcpus: 1},
               expires_at: expires_at
             })
  end

  test "reconciles and deletes a managed VM with a stable generation", %{scheduler: scheduler} do
    record = %{
      vm_id: "vm-#{System.unique_integer([:positive])}",
      generation: 1,
      desired: :running,
      domain_spec: domain_spec()
    }

    assert :ok = Scheduler.ensure_vm(scheduler, "ensure-vm", record)
    assert :ok = Scheduler.delete_vm(scheduler, "delete-vm", record)
  end

  test "rejects replacing an existing VM generation", %{scheduler: scheduler} do
    vm_id = "vm-#{System.unique_integer([:positive])}"

    assert :ok =
             Scheduler.ensure_vm(scheduler, "ensure-old", %{
               vm_id: vm_id,
               generation: 1,
               desired: :running,
               domain_spec: domain_spec()
             })

    assert {:error, %{category: :conflict}} =
             Scheduler.ensure_vm(scheduler, "ensure-new", %{
               vm_id: vm_id,
               generation: 2,
               desired: :running,
               domain_spec: domain_spec()
             })
  end

  test "immediately reports changed observed usage", %{scheduler: scheduler} do
    Scheduler.report_observed_usage(scheduler, %{ram_bytes: 10, vcpus: 1})
    assert_receive {:report, %{type: :observed_usage_changed, usage: %{ram_bytes: 10, vcpus: 1}}}
  end

  test "serializes concurrent offers so capacity is never overcommitted", %{scheduler: scheduler} do
    expires_at = System.system_time(:millisecond) + 60_000

    results =
      1..8
      |> Task.async_stream(
        fn index ->
          Scheduler.offer(scheduler, %{
            idempotency_key: "concurrent-#{index}",
            reservation_id: "concurrent-r#{index}",
            resources: %{ram_bytes: 60, vcpus: 2},
            expires_at: expires_at
          })
        end,
        max_concurrency: 8,
        ordered: false
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, _}, &1)) == 7
  end

  test "recovers idempotent commands after an HSM process restart", context do
    command = %{
      idempotency_key: "restart-offer",
      reservation_id: "restart-r1",
      resources: %{ram_bytes: 60, vcpus: 2},
      expires_at: System.system_time(:millisecond) + 60_000
    }

    assert {:ok, %{id: "restart-r1"}} = Scheduler.offer(context.scheduler, command)
    GenServer.stop(context.scheduler)
    GenServer.stop(context.ledger)
    GenServer.stop(context.store)
    GenServer.stop(context.command_store)

    {:ok, _} = Ledger.start_link(name: context.ledger, state_dir: context.state_dir)

    {:ok, _} =
      HypervisorSchedulerModule.VMStore.start_link(
        name: context.store,
        state_dir: context.state_dir
      )

    {:ok, _} =
      HypervisorSchedulerModule.CommandStore.start_link(
        name: context.command_store,
        state_dir: context.state_dir
      )

    {:ok, _} =
      Scheduler.start_link(
        name: context.scheduler,
        config: context.config,
        ledger: context.ledger,
        store: context.store,
        command_store: context.command_store,
        agent_supervisor: HypervisorSchedulerModule.VMAgentSupervisor,
        adapter: Adapter,
        reporter: context.reporter
      )

    assert {:ok, %{id: "restart-r1"}} = Scheduler.offer(context.scheduler, command)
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
