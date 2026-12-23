defmodule CommandControlModule.WorkflowTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.{FakeIPAM, Workflow}
  alias LibvirtexCore.Domain.VMRequest

  setup do
    ipam = String.to_atom("workflow_ipam_#{System.unique_integer([:positive])}")
    workflow = String.to_atom("workflow_#{System.unique_integer([:positive])}")
    parent = self()

    start_process(FakeIPAM, name: ipam, subnets: %{"subnet-a" => ["192.0.2.10"]})

    callbacks = %{
      commit: fn host, key, reservation ->
        send(parent, {:commit, host, key, reservation})
        :ok
      end,
      release: fn host, key, reservation ->
        send(parent, {:release, host, key, reservation})
        :ok
      end,
      ensure: fn host, key, record ->
        send(parent, {:ensure, host, key, record})
        :ok
      end,
      delete: fn host, key, record ->
        send(parent, {:delete, host, key, record})
        :ok
      end,
      reserve_ip: &FakeIPAM.reserve(ipam, &1),
      confirm_ip: &FakeIPAM.confirm(ipam, &1),
      release_ip: &FakeIPAM.release(ipam, &1)
    }

    start_supervised!(
      {Workflow,
       name: workflow,
       callbacks: callbacks,
       hypervisors: %{"hv-1" => %{ipam_subnet_id: "subnet-a"}}}
    )

    %{workflow: workflow}
  end

  test "commits, allocates, ensures, confirms, and deletes with stable handoff keys", %{
    workflow: workflow
  } do
    request = request("vm-1")

    elected =
      Map.put(elected("vm-1"), :losing_offers, [
        %{hsm_id: "hv-2", reservation_id: "reservation-2"}
      ])

    assert {:ok, %{request: %{lifecycle_state: :running}, lease: lease}} =
             Workflow.provision(workflow, request, elected)

    lease_ref = lease.provider_ref
    assert_receive {:commit, "hv-1", "vm-1:1:commit", "reservation-1"}
    assert_receive {:ensure, "hv-1", "vm-1:1:ensure", %{lease_ref: ^lease_ref}}
    assert_receive {:release, "hv-2", "vm-1:1:release:hv-2", "reservation-2"}
    assert Enum.all?(Workflow.operations(workflow, "vm-1"), &(&1.state == :completed))

    placement = %{
      hypervisor_id: "hv-1",
      generation: 1,
      reservation_id: "reservation-1",
      lease_ref: lease.provider_ref
    }

    assert {:ok, %{lifecycle_state: :absent}} =
             Workflow.delete(workflow, %{request | lifecycle_state: :running}, placement)

    assert_receive {:delete, "hv-1", "vm-1:1:delete:vm", ^placement}
    assert_receive {:release, "hv-1", "vm-1:1:delete:reservation", "reservation-1"}
  end

  test "compensates a failed ensure by releasing the reservation" do
    failing = String.to_atom("workflow_fail_#{System.unique_integer([:positive])}")
    parent = self()

    callbacks = %{
      commit: fn _, _, _ -> :ok end,
      release: fn host, _, reservation ->
        send(parent, {:released, host, reservation})
        :ok
      end,
      ensure: fn _, _, _ -> {:error, LibvirtexCore.Error.new(:unavailable, "HSM failed")} end,
      delete: fn _, _, _ -> :ok end,
      reserve_ip: fn request ->
        {:ok,
         %LibvirtexCore.Domain.IPLease{
           provider_ref: "lease-fail",
           address: "192.0.2.10",
           prefix: 24,
           vm_request_id: request.vm_request_id,
           hypervisor_id: request.hypervisor_id,
           subnet_id: request.subnet_id
         }}
      end,
      confirm_ip: fn _ -> {:error, LibvirtexCore.Error.new(:unavailable, "not used")} end,
      release_ip: fn _ -> :ok end
    }

    {:ok, pid} =
      Workflow.start_link(
        name: failing,
        callbacks: callbacks,
        hypervisors: %{"hv-1" => %{ipam_subnet_id: "subnet-a"}}
      )

    on_exit(fn -> if Process.alive?(pid), do: GenServer.stop(pid) end)

    assert {:error, %{category: :unavailable}} =
             Workflow.provision(failing, request("vm-fail"), elected("vm-fail"))

    assert_receive {:released, "hv-1", "reservation-1"}
  end

  test "releases the fake lease when provisioning fails" do
    ipam = String.to_atom("workflow_compensation_ipam_#{System.unique_integer([:positive])}")
    workflow = String.to_atom("workflow_compensation_#{System.unique_integer([:positive])}")

    start_supervised!({FakeIPAM, name: ipam, subnets: %{"subnet-a" => ["192.0.2.10"]}})

    start_process(
      Workflow,
      name: workflow,
      callbacks: %{
        commit: fn _, _, _ -> :ok end,
        release: fn _, _, _ -> :ok end,
        ensure: fn _, _, _ -> {:error, LibvirtexCore.Error.new(:unavailable, "HSM failed")} end,
        delete: fn _, _, _ -> :ok end,
        reserve_ip: &FakeIPAM.reserve(ipam, &1),
        confirm_ip: &FakeIPAM.confirm(ipam, &1),
        release_ip: &FakeIPAM.release(ipam, &1)
      },
      hypervisors: %{"hv-1" => %{ipam_subnet_id: "subnet-a"}}
    )

    assert {:error, %{category: :unavailable}} =
             Workflow.provision(workflow, request("vm-compensated"), elected("vm-compensated"))

    assert [%{state: :released}] = FakeIPAM.leases(ipam)
  end

  test "uses subnet-specific fake leases for placements on different hosts" do
    ipam = String.to_atom("workflow_multi_host_ipam_#{System.unique_integer([:positive])}")
    workflow = String.to_atom("workflow_multi_host_#{System.unique_integer([:positive])}")

    start_process(
      FakeIPAM,
      name: ipam,
      subnets: %{"subnet-a" => ["192.0.2.10"], "subnet-b" => ["198.51.100.10"]}
    )

    callbacks = %{
      commit: fn _, _, _ -> :ok end,
      release: fn _, _, _ -> :ok end,
      ensure: fn _, _, _ -> :ok end,
      delete: fn _, _, _ -> :ok end,
      reserve_ip: &FakeIPAM.reserve(ipam, &1),
      confirm_ip: &FakeIPAM.confirm(ipam, &1),
      release_ip: &FakeIPAM.release(ipam, &1)
    }

    start_process(
      Workflow,
      name: workflow,
      callbacks: callbacks,
      hypervisors: %{
        "hv-a" => %{ipam_subnet_id: "subnet-a"},
        "hv-b" => %{ipam_subnet_id: "subnet-b"}
      }
    )

    assert {:ok, %{lease: %{address: "192.0.2.10"}}} =
             Workflow.provision(workflow, request("vm-on-a"), elected_for("hv-a"))

    assert {:ok, %{lease: %{address: "198.51.100.10"}}} =
             Workflow.provision(workflow, request("vm-on-b"), elected_for("hv-b"))
  end

  test "replays safely after a CCM crash at every external workflow boundary" do
    for boundary <- [:commit, :reserve_ip, :ensure_vm, :confirm_ip, :release_losing_offer] do
      ipam =
        String.to_atom("workflow_restart_ipam_#{boundary}_#{System.unique_integer([:positive])}")

      workflow =
        String.to_atom("workflow_restart_#{boundary}_#{System.unique_integer([:positive])}")

      tracker = start_tracker()

      start_process(FakeIPAM, name: ipam, subnets: %{"subnet-a" => ["192.0.2.10"]})

      pid =
        start_process(
          Workflow,
          name: workflow,
          callbacks: restart_callbacks(ipam, tracker, boundary),
          hypervisors: %{"hv-1" => %{ipam_subnet_id: "subnet-a"}}
        )

      Process.unlink(pid)
      monitor = Process.monitor(pid)

      elected =
        elected("vm-restart-#{boundary}")
        |> Map.put(:losing_offers, [%{hsm_id: "hv-2", reservation_id: "losing"}])

      spawn(fn -> Workflow.provision(workflow, request("vm-restart-#{boundary}"), elected) end)

      assert_receive {:workflow_boundary_reached, ^boundary}
      Process.exit(pid, :kill)
      assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}

      start_process(
        Workflow,
        name: workflow,
        callbacks: restart_callbacks(ipam, tracker, nil),
        hypervisors: %{"hv-1" => %{ipam_subnet_id: "subnet-a"}}
      )

      assert {:ok, [{:ok, %{request: %{lifecycle_state: :running}}}]} =
               Workflow.recover(workflow, [
                 %{request: request("vm-restart-#{boundary}"), elected: elected}
               ])

      assert MapSet.size(Agent.get(tracker, & &1.effects)) == 5
      assert [%{state: :confirmed}] = FakeIPAM.leases(ipam)
    end
  end

  test "replays an incomplete workflow with its persisted request and election", %{
    workflow: workflow
  } do
    request = request("vm-recovered")
    elected = elected("vm-recovered")

    assert {:ok, [{:ok, %{request: %{lifecycle_state: :running}}}]} =
             Workflow.recover(workflow, [%{request: request, elected: elected}])

    assert_receive {:commit, "hv-1", "vm-recovered:1:commit", "reservation-1"}
    assert_receive {:ensure, "hv-1", "vm-recovered:1:ensure", _record}
  end

  test "replays an interrupted deletion from its persisted placement", %{workflow: workflow} do
    request = %{request("vm-delete-recovered") | lifecycle_state: :running}

    placement = %{
      hypervisor_id: "hv-1",
      generation: 1,
      reservation_id: "reservation-1",
      lease_ref: "unknown-lease"
    }

    assert {:ok, [{:ok, %{lifecycle_state: :absent}}]} =
             Workflow.recover(workflow, [
               %{action: :delete, request: request, placement: placement}
             ])

    assert_receive {:delete, "hv-1", "vm-delete-recovered:1:delete:vm", ^placement}
    assert_receive {:release, "hv-1", "vm-delete-recovered:1:delete:reservation", "reservation-1"}
  end

  defp request(id),
    do: %VMRequest{
      id: id,
      idempotency_key: id <> "-key",
      ram_bytes: 1024,
      vcpus: 1,
      lifecycle_state: :placing
    }

  defp elected(_id),
    do: %{
      generation: 1,
      elected_hsm_id: "hv-1",
      elected_offer: %{hsm_id: "hv-1", reservation_id: "reservation-1"}
    }

  defp elected_for(hsm_id),
    do: %{
      generation: 1,
      elected_hsm_id: hsm_id,
      elected_offer: %{hsm_id: hsm_id, reservation_id: "reservation-#{hsm_id}"}
    }

  defp start_process(module, options) do
    {:ok, pid} = module.start_link(options)
    on_exit(fn -> if Process.alive?(pid), do: GenServer.stop(pid) end)
    pid
  end

  defp start_tracker do
    {:ok, tracker} = Agent.start_link(fn -> %{effects: MapSet.new(), paused?: false} end)
    on_exit(fn -> if Process.alive?(tracker), do: Agent.stop(tracker) end)
    tracker
  end

  defp restart_callbacks(ipam, tracker, boundary) do
    test_pid = self()

    callback = fn step, key, action ->
      result = action.()

      pause? =
        Agent.get_and_update(tracker, fn state ->
          effects = MapSet.put(state.effects, {step, key})
          pause? = step == boundary and not state.paused?
          {pause?, %{state | effects: effects, paused?: state.paused? or pause?}}
        end)

      if pause? do
        send(test_pid, {:workflow_boundary_reached, step})

        receive do
          :continue -> result
        end
      else
        result
      end
    end

    %{
      commit: fn _, key, _ -> callback.(:commit, key, fn -> :ok end) end,
      release: fn _, key, _ -> callback.(:release_losing_offer, key, fn -> :ok end) end,
      ensure: fn _, key, _ -> callback.(:ensure_vm, key, fn -> :ok end) end,
      delete: fn _, key, _ -> callback.(:delete_vm, key, fn -> :ok end) end,
      reserve_ip: fn request ->
        callback.(:reserve_ip, request.idempotency_key, fn -> FakeIPAM.reserve(ipam, request) end)
      end,
      confirm_ip: fn ref -> callback.(:confirm_ip, ref, fn -> FakeIPAM.confirm(ipam, ref) end) end,
      release_ip: fn ref -> callback.(:release_ip, ref, fn -> FakeIPAM.release(ipam, ref) end) end
    }
  end
end
