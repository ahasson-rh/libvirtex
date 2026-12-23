defmodule CommandControlModule.HSMClientTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.HSMClient

  defmodule SchedulerStub do
    use GenServer

    def start_link(test_pid), do: GenServer.start_link(__MODULE__, test_pid)

    @impl true
    def init(test_pid), do: {:ok, test_pid}

    @impl true
    def handle_call(command, _from, test_pid) do
      send(test_pid, {:hsm_command, command})
      {:reply, :ok, test_pid}
    end
  end

  setup do
    {:ok, scheduler} = SchedulerStub.start_link(self())
    %{callbacks: HSMClient.callbacks(%{"hsm-1" => scheduler})}
  end

  test "maps workflow commands to the elected scheduler", %{callbacks: callbacks} do
    assert :ok = callbacks.commit.("hsm-1", "commit-key", "reservation-1")
    assert_receive {:hsm_command, {:commit, "commit-key", "reservation-1"}}

    assert :ok = callbacks.release.("hsm-1", "release-key", "reservation-1")
    assert_receive {:hsm_command, {:release, "release-key", "reservation-1"}}

    assert :ok =
             callbacks.ensure.("hsm-1", "ensure-key", %{
               vm_id: "vm-1",
               generation: 1,
               hypervisor_id: "hsm-1",
               reservation_id: "reservation-1",
               lease_ref: "lease-1",
               desired: :running,
               domain_spec: %{}
             })

    assert_receive {:hsm_command, {:ensure_command, "ensure-key", %{vm_id: "vm-1"}}}

    placement = %{vm_request_id: "vm-1", generation: 1, domain_spec: %{}}
    assert :ok = callbacks.delete.("hsm-1", "delete-key", placement)

    assert_receive {:hsm_command, {:delete_vm, "delete-key", %{vm_id: "vm-1", desired: :absent}}}
  end

  test "reports an unavailable elected HSM", %{callbacks: callbacks} do
    assert {:error, %{category: :unavailable}} =
             callbacks.commit.("missing-hsm", "commit-key", "reservation-1")
  end
end
