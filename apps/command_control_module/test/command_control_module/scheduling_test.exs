defmodule CommandControlModule.SchedulingTest do
  use ExUnit.Case, async: true
  alias CommandControlModule.Scheduling

  test "selects lowest projected utilization and stable HSM id on ties" do
    assert {:ok, %{hsm_id: "hsm-a"}} =
             Scheduling.select_offer([
               %{hsm_id: "hsm-z", resources: %{projected_utilization: 0.5}},
               %{hsm_id: "hsm-b", resources: %{projected_utilization: 0.2}},
               %{hsm_id: "hsm-a", resources: %{projected_utilization: 0.2}}
             ])
  end

  test "rejects an empty election" do
    assert {:error, %{category: :unavailable}} = Scheduling.select_offer([])
  end
end
