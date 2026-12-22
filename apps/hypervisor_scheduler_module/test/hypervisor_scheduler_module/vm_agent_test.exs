defmodule HypervisorSchedulerModule.VMAgentTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.VMAgent

  defmodule Adapter do
    def ensure_vm("vm-1", 2, %{libvirtex_vm_id: "vm-1", placement_generation: 2}), do: :ok
    def ensure_vm(_, _, _), do: {:error, :generation_mismatch}
    def delete_vm(_, _), do: :ok
  end

  test "reconciles using VM identity and placement generation metadata" do
    {:ok, agent} =
      VMAgent.start_link(adapter: Adapter, vm_id: "vm-1", generation: 2, desired: :running)

    assert :ok = VMAgent.reconcile(agent)
  end
end
