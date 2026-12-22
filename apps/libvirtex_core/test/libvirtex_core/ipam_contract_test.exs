defmodule LibvirtexCore.Behaviours.IPAMContractTest do
  use ExUnit.Case, async: true

  alias LibvirtexCore.Error

  defmodule Adapter do
    @behaviour LibvirtexCore.Behaviours.IPAM

    def reserve(request), do: {:ok, request}
    def confirm(_provider_ref), do: {:error, Error.new(:not_found, "not found")}
    def release(_provider_ref), do: :ok
    def lookup(_provider_ref), do: {:ok, nil}
  end

  test "reserve request has one API for VM and layout-plan reservations" do
    request = %{
      vm_request_id: "vm",
      hypervisor_id: "hv",
      subnet_id: "subnet",
      idempotency_key: "key",
      requested_address: "192.0.2.10",
      reservation_purpose: :layout_plan
    }

    assert request.reservation_purpose in [:vm, :layout_plan]
    assert request.requested_address == "192.0.2.10"
    assert {:ok, ^request} = Adapter.reserve(request)
  end

  test "error retry policy distinguishes terminal and uncertain outcomes" do
    assert Error.retry_policy(:subnet_exhausted) == :never
    assert Error.retry_policy(:authentication) == :never
    assert Error.retry_policy(:timeout) == :bounded_backoff
    assert Error.retry_policy(:unknown) == :reconcile
  end
end
