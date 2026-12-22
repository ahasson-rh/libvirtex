defmodule HypervisorSchedulerModule.LedgerTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.Ledger

  setup do
    state_dir = Path.join(System.tmp_dir!(), "hsm-ledger-#{System.unique_integer([:positive])}")
    File.rm_rf!(state_dir)
    name = String.to_atom("ledger_#{System.unique_integer([:positive])}")
    {:ok, _} = Ledger.start_link(name: name, state_dir: state_dir)
    %{ledger: name, state_dir: state_dir}
  end

  test "holds, commits, releases, and recovers reservations", %{
    ledger: ledger,
    state_dir: state_dir
  } do
    expires_at = System.system_time(:millisecond) + 60_000

    assert {:ok, %{state: :held}} =
             Ledger.hold(ledger, "r1", %{ram_bytes: 10, vcpus: 1}, expires_at)

    assert {:ok, %{state: :committed}} = Ledger.commit(ledger, "r1")
    assert %{ram_bytes: 10, vcpus: 1} = Ledger.usage(ledger)
    assert :ok = Ledger.release(ledger, "r1")
    assert %{ram_bytes: 0, vcpus: 0} = Ledger.usage(ledger)

    assert {:ok, _} = Ledger.hold(ledger, "r2", %{ram_bytes: 10, vcpus: 1}, expires_at)
    GenServer.stop(ledger)
    {:ok, _} = Ledger.start_link(name: ledger, state_dir: state_dir)
    assert Map.has_key?(Ledger.reservations(ledger), "r2")
  end

  test "expires provisional holds", %{ledger: ledger} do
    assert {:ok, _} =
             Ledger.hold(
               ledger,
               "expired",
               %{ram_bytes: 10, vcpus: 1},
               System.system_time(:millisecond) - 1
             )

    assert %{ram_bytes: 0, vcpus: 0} = Ledger.usage(ledger)
  end

  test "keeps a committed reservation after its original hold deadline", %{ledger: ledger} do
    assert {:ok, _} =
             Ledger.hold(
               ledger,
               "committed",
               %{ram_bytes: 10, vcpus: 1},
               System.system_time(:millisecond) + 60_000
             )

    assert {:ok, %{state: :committed}} = Ledger.commit(ledger, "committed")
    assert %{ram_bytes: 10, vcpus: 1} = Ledger.usage(ledger)
  end
end
