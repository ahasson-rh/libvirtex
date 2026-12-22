defmodule HypervisorSchedulerModule.ConfigTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.Config

  test "rejects incomplete and invalid capacity configuration" do
    assert {:error, _} = Config.new(%{})

    assert {:error, _} =
             Config.new(%{
               host_id: "hv",
               ram_bytes: 0,
               vcpus: 1,
               ipam_subnet_id: "s",
               libvirt_socket: "socket",
               state_dir: "state",
               ccm_endpoint: "ccm",
               node_name: "node"
             })
  end
end
