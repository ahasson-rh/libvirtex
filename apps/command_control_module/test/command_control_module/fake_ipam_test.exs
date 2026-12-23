defmodule CommandControlModule.FakeIPAMTest do
  use ExUnit.Case, async: true

  alias CommandControlModule.FakeIPAM

  setup do
    name = String.to_atom("fake_ipam_#{System.unique_integer([:positive])}")

    start_supervised!(
      {FakeIPAM,
       name: name,
       subnets: %{
         "subnet-a" => ["192.0.2.10", "192.0.2.11"],
         "subnet-b" => ["198.51.100.10"]
       }}
    )

    %{ipam: name}
  end

  test "allocates from the requested subnet idempotently and releases safely", %{ipam: ipam} do
    request = %{
      vm_request_id: "vm-1",
      hypervisor_id: "hv-1",
      subnet_id: "subnet-a",
      idempotency_key: "key-1",
      requested_address: nil,
      reservation_purpose: :vm
    }

    assert {:ok, lease} = FakeIPAM.reserve(ipam, request)
    assert lease.address == "192.0.2.10"
    assert {:ok, ^lease} = FakeIPAM.reserve(ipam, request)
    assert {:ok, confirmed} = FakeIPAM.confirm(ipam, lease.provider_ref)
    assert confirmed.state == :confirmed
    assert :ok = FakeIPAM.release(ipam, lease.provider_ref)
    assert :ok = FakeIPAM.release(ipam, lease.provider_ref)
  end

  test "reports subnet exhaustion", %{ipam: ipam} do
    for key <- ["one", "two"] do
      assert {:ok, _} =
               FakeIPAM.reserve(ipam, %{
                 vm_request_id: key,
                 hypervisor_id: "hv-1",
                 subnet_id: "subnet-a",
                 idempotency_key: key,
                 requested_address: nil,
                 reservation_purpose: :vm
               })
    end

    assert {:error, %{category: :subnet_exhausted}} =
             FakeIPAM.reserve(ipam, %{
               vm_request_id: "three",
               hypervisor_id: "hv-1",
               subnet_id: "subnet-a",
               idempotency_key: "three",
               requested_address: nil,
               reservation_purpose: :vm
             })
  end

  test "allocates independently for two host subnets", %{ipam: ipam} do
    assert {:ok, %{address: "192.0.2.10"}} =
             FakeIPAM.reserve(ipam, %{
               vm_request_id: "vm-a",
               hypervisor_id: "hv-a",
               subnet_id: "subnet-a",
               idempotency_key: "a",
               requested_address: nil,
               reservation_purpose: :vm
             })

    assert {:ok, %{address: "198.51.100.10"}} =
             FakeIPAM.reserve(ipam, %{
               vm_request_id: "vm-b",
               hypervisor_id: "hv-b",
               subnet_id: "subnet-b",
               idempotency_key: "b",
               requested_address: nil,
               reservation_purpose: :vm
             })
  end

  test "honors an available requested address and exposes released leases", %{ipam: ipam} do
    assert {:ok, %{address: "192.0.2.11"} = lease} =
             FakeIPAM.reserve(ipam, %{
               vm_request_id: "vm-requested",
               hypervisor_id: "hv-a",
               subnet_id: "subnet-a",
               idempotency_key: "requested",
               requested_address: "192.0.2.11",
               reservation_purpose: :vm
             })

    assert :ok = FakeIPAM.release(ipam, lease.provider_ref)
    assert [%{provider_ref: provider_ref, state: :released}] = FakeIPAM.leases(ipam)
    assert provider_ref == lease.provider_ref
  end
end
