defmodule HypervisorSchedulerModule.VMAgentTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.VMAgent

  defmodule Adapter do
    def ensure_vm("vm-1", 2, %{libvirtex_vm_id: "vm-1", placement_generation: 2, domain_xml: xml})
        when is_binary(xml),
        do: :ok

    def ensure_vm(_, _, _), do: {:error, :generation_mismatch}
    def delete_vm(_, _), do: :ok
  end

  test "reconciles using VM identity and placement generation metadata" do
    {:ok, agent} =
      VMAgent.start_link(
        adapter: Adapter,
        vm_id: "vm-1",
        generation: 2,
        desired: :running,
        domain_spec: domain_spec()
      )

    assert :ok = VMAgent.reconcile(agent)

    assert :ok =
             VMAgent.reconcile(agent, %{
               vm_id: "vm-1",
               generation: 2,
               desired: :running,
               domain_spec: domain_spec()
             })

    assert {:error, %{category: :conflict}} =
             VMAgent.reconcile(agent, %{vm_id: "vm-1", generation: 3, desired: :running})
  end

  defp domain_spec do
    %{
      uuid: "f9dd1161-04a5-4c9e-b840-9a4783986b03",
      ram_bytes: 1_073_741_824,
      vcpus: 2,
      disk_path: "/var/lib/libvirtex/vm-1.qcow2",
      bridge: "br0",
      mac_address: "52:54:00:00:00:01"
    }
  end
end
