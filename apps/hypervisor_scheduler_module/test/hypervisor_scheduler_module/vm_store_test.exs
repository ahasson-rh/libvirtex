defmodule HypervisorSchedulerModule.VMStoreTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.VMStore

  test "does not overwrite a VM with a different placement generation" do
    state_dir = Path.join(System.tmp_dir!(), "hsm-vms-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)
    name = String.to_atom("vms_#{System.unique_integer([:positive])}")
    {:ok, _} = VMStore.start_link(name: name, state_dir: state_dir)

    assert :ok = VMStore.put(name, %{vm_id: "vm-1", generation: 2, desired: :running})

    assert {:error, %{category: :conflict}} =
             VMStore.put(name, %{vm_id: "vm-1", generation: 3, desired: :running})

    assert [%{generation: 2}] = VMStore.all(name)
  end
end
