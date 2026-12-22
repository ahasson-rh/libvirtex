defmodule HypervisorSchedulerModule.ReporterTest do
  use ExUnit.Case, async: true

  alias HypervisorSchedulerModule.Reporter

  test "reports immediate events and periodic snapshots" do
    name = String.to_atom("reporter_#{System.unique_integer([:positive])}")
    test_pid = self()

    {:ok, _} =
      Reporter.start_link(
        name: name,
        interval: 10,
        sink: &send(test_pid, {:report, &1}),
        snapshot: fn -> %{type: :heartbeat} end
      )

    Reporter.report(name, %{type: :reservation_changed})
    assert_receive {:report, %{type: :reservation_changed}}
    assert_receive {:report, %{type: :heartbeat}}, 100
  end
end
