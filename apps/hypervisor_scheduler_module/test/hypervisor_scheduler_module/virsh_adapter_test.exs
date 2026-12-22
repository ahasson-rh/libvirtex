defmodule HypervisorSchedulerModule.VirshAdapterTest do
  use ExUnit.Case, async: false

  alias HypervisorSchedulerModule.VirshAdapter

  setup do
    on_exit(fn -> Application.delete_env(:hypervisor_scheduler_module, :virsh_runner) end)
    :ok
  end

  test "reports listed domains as unmanaged" do
    Application.put_env(:hypervisor_scheduler_module, :virsh_runner, fn
      ["list", "--all", "--name"] -> {"domain-a\ndomain-b\n", 0}
      ["dumpxml", domain] -> {unmanaged_xml(domain), 0}
      ["domstate", _domain] -> {"shut off\n", 0}
    end)

    assert {:ok,
            [
              %{
                domain: "domain-a",
                managed?: false,
                resources: %{ram_bytes: 1_073_741_824, vcpus: 2}
              },
              %{
                domain: "domain-b",
                managed?: false,
                resources: %{ram_bytes: 1_073_741_824, vcpus: 2}
              }
            ]} = VirshAdapter.observe()
  end

  test "returns a provider error when virsh fails" do
    Application.put_env(:hypervisor_scheduler_module, :virsh_runner, fn _ ->
      {"socket unavailable", 1}
    end)

    assert {:error, {:virsh_exit, 1}} = VirshAdapter.observe()
  end

  test "defines a missing domain from the Agent-produced XML and starts it" do
    test_pid = self()

    Application.put_env(:hypervisor_scheduler_module, :virsh_runner, fn
      ["dominfo", "vm-1"] ->
        {"error: failed to get domain", 1}

      ["define", path] ->
        send(test_pid, {:defined, File.read!(path)})
        {"", 0}

      ["start", "vm-1"] ->
        {"", 0}
    end)

    assert :ok = VirshAdapter.ensure_vm("vm-1", 1, %{domain_xml: "<domain>definition</domain>"})
    assert_receive {:defined, "<domain>definition</domain>"}
  end

  test "does not mutate a domain with mismatched metadata" do
    Application.put_env(:hypervisor_scheduler_module, :virsh_runner, fn
      ["dominfo", "vm-1"] -> {"", 0}
      ["dumpxml", "vm-1"] -> {identity_xml("another-vm", 1), 0}
    end)

    assert {:error, %{category: :conflict}} =
             VirshAdapter.ensure_vm("vm-1", 1, %{domain_xml: "unused"})
  end

  test "stops and undefines only a domain with matching metadata" do
    test_pid = self()

    Application.put_env(:hypervisor_scheduler_module, :virsh_runner, fn
      ["dominfo", "vm-1"] ->
        {"", 0}

      ["dumpxml", "vm-1"] ->
        {identity_xml("vm-1", 2), 0}

      ["domstate", "vm-1"] ->
        {"running\n", 0}

      [command, "vm-1"] when command in ["destroy", "undefine"] ->
        send(test_pid, command)
        {"", 0}
    end)

    assert :ok = VirshAdapter.delete_vm("vm-1", 2)
    assert_receive "destroy"
    assert_receive "undefine"
  end

  defp identity_xml(vm_id, generation) do
    "<libvirtex:vm-request-id>#{vm_id}</libvirtex:vm-request-id>" <>
      "<libvirtex:placement-generation>#{generation}</libvirtex:placement-generation>"
  end

  defp unmanaged_xml(name) do
    "<domain><name>#{name}</name><currentMemory unit='KiB'>1048576</currentMemory><vcpu>2</vcpu></domain>"
  end
end
