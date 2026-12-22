defmodule HypervisorSchedulerModule.CommandStoreTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.CommandStore

  test "recovers results and rejects reuse for a different command" do
    state_dir = Path.join(System.tmp_dir!(), "hsm-commands-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)
    name = String.to_atom("commands_#{System.unique_integer([:positive])}")
    command = %{reservation_id: "r1"}

    {:ok, _} = CommandStore.start_link(name: name, state_dir: state_dir)
    assert :new = CommandStore.fetch(name, {:offer, "key-1"}, command)

    assert {:ok, {:ok, "result"}} =
             CommandStore.put(name, {:offer, "key-1"}, command, {:ok, "result"})

    GenServer.stop(name)

    {:ok, _} = CommandStore.start_link(name: name, state_dir: state_dir)
    assert {:ok, {:ok, "result"}} = CommandStore.fetch(name, {:offer, "key-1"}, command)

    assert {:error, %{category: :conflict}} =
             CommandStore.fetch(name, {:offer, "key-1"}, %{reservation_id: "r2"})
  end
end
