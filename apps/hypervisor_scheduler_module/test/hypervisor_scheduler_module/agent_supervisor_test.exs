defmodule HypervisorSchedulerModule.AgentSupervisorTest do
  use ExUnit.Case, async: false

  alias HypervisorSchedulerModule.{AgentSupervisor, VMStore}

  defmodule Adapter do
    def ensure_vm(_, _, _), do: :ok
    def delete_vm(_, _), do: :ok
  end

  test "starts one registered agent per VM and recovers stored VM records" do
    supervisor = String.to_atom("agents_#{System.unique_integer([:positive])}")
    store = String.to_atom("agent_store_#{System.unique_integer([:positive])}")
    state_dir = Path.join(System.tmp_dir!(), "hsm-agents-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)

    record = %{
      vm_id: "agent-vm-#{System.unique_integer([:positive])}",
      generation: 1,
      desired: :running
    }

    {:ok, _} = DynamicSupervisor.start_link(strategy: :one_for_one, name: supervisor)
    {:ok, _} = VMStore.start_link(name: store, state_dir: state_dir)
    assert :ok = VMStore.put(store, record)

    assert [{:ok, pid}] = AgentSupervisor.recover(supervisor, store, Adapter)
    assert {:ok, ^pid} = AgentSupervisor.ensure(supervisor, record, Adapter)
    Process.exit(pid, :kill)

    replacement = eventually_agent(record.vm_id, pid)
    assert replacement != pid

    assert :ok = AgentSupervisor.stop(supervisor, record.vm_id)
    assert :ok = AgentSupervisor.stop(supervisor, record.vm_id)
  end

  defp eventually_agent(vm_id, previous, attempts \\ 20)
  defp eventually_agent(_vm_id, _previous, 0), do: flunk("VM Agent did not restart")

  defp eventually_agent(vm_id, previous, attempts) do
    case Registry.lookup(HypervisorSchedulerModule.VMRegistry, vm_id) do
      [{pid, _}] when pid != previous ->
        pid

      _ ->
        Process.sleep(5)
        eventually_agent(vm_id, previous, attempts - 1)
    end
  end
end
