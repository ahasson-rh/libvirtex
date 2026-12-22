defmodule HypervisorSchedulerModule.SchedulerTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.{Config, Ledger, Scheduler}

  setup do
    state_dir =
      Path.join(System.tmp_dir!(), "hsm-scheduler-#{System.unique_integer([:positive])}")

    ledger = String.to_atom("ledger_#{System.unique_integer([:positive])}")
    scheduler = String.to_atom("scheduler_#{System.unique_integer([:positive])}")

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
    {:ok, _} = Scheduler.start_link(name: scheduler, config: config, ledger: ledger)
    %{scheduler: scheduler}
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
end
