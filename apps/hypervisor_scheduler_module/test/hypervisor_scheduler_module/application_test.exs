defmodule HypervisorSchedulerModule.ApplicationTest do
  use ExUnit.Case, async: false

  test "starts its supervisor" do
    assert {:error, {:already_started, pid}} =
             HypervisorSchedulerModule.Application.start(:normal, [])

    assert Process.alive?(pid)
  end
end
