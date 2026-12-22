defmodule LibvirtexCore.LifecycleTest do
  use ExUnit.Case, async: true

  alias LibvirtexCore.{Error, Lifecycle}
  alias LibvirtexCore.Domain.{DNSRecord, Operation, PlanAddressReservation, PlanDeployment}

  test "transitions each durable workflow through its valid next state" do
    assert {:ok, %Operation{state: :running}} =
             Lifecycle.transition(
               %Operation{id: "o", idempotency_key: "k", step: :ensure},
               :running
             )

    assert {:ok, %DNSRecord{state: :published}} =
             Lifecycle.transition(
               %DNSRecord{
                 vm_request_id: "v",
                 fqdn: "v.example",
                 address: "192.0.2.1",
                 zone: "example"
               },
               :published
             )

    assert {:ok, %PlanDeployment{state: :deploying}} =
             Lifecycle.transition(
               %PlanDeployment{id: "d", environment_id: "e", plan_id: "p"},
               :deploying
             )

    reservation = %PlanAddressReservation{
      id: "r",
      plan_id: "p",
      layout_entry_id: "l",
      subnet_id: "s",
      idempotency_key: "k"
    }

    assert {:ok, %PlanAddressReservation{state: :reserved}} =
             Lifecycle.transition(reservation, :reserved)
  end

  test "rejects invalid transitions with conflict errors" do
    deployment = %PlanDeployment{id: "d", environment_id: "e", plan_id: "p", state: :active}
    assert {:error, %Error{category: :conflict}} = Lifecycle.transition(deployment, :deploying)
  end
end
