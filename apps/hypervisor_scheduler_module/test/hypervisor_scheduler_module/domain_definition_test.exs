defmodule HypervisorSchedulerModule.DomainDefinitionTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.DomainDefinition

  test "renders HSM-owned XML with escaped values and Libvirtex identity metadata" do
    spec = %{
      uuid: "f9dd1161-04a5-4c9e-b840-9a4783986b03",
      ram_bytes: 1_073_741_824,
      vcpus: 2,
      disk_path: "/var/lib/libvirtex/vm<&>.qcow2",
      bridge: "br0",
      mac_address: "52:54:00:00:00:01"
    }

    assert {:ok, xml} = DomainDefinition.build("vm-1", 7, spec)
    assert xml =~ "<libvirtex:vm-request-id>vm-1</libvirtex:vm-request-id>"
    assert xml =~ "<libvirtex:placement-generation>7</libvirtex:placement-generation>"
    assert xml =~ "file='/var/lib/libvirtex/vm&lt;&amp;&gt;.qcow2'"
    assert xml =~ "<memory unit='KiB'>1048576</memory>"
  end

  test "rejects an incomplete domain specification" do
    assert {:error, %{category: :validation}} = DomainDefinition.build("vm-1", 1, %{})
  end
end
