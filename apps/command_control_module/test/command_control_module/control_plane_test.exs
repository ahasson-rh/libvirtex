defmodule CommandControlModule.ControlPlaneTest do
  use ExUnit.Case, async: false

  alias CommandControlModule.ControlPlane
  alias LibvirtexCluster.{Config, Registry}

  setup do
    directory =
      Path.join(System.tmp_dir!(), "ccm-control-plane-#{System.unique_integer([:positive])}")

    {:ok, config} = Config.new(%{role: :ccm, mnesia_dir: directory, bootstrap?: true})
    registry_name = String.to_atom("ccm_registry_#{System.unique_integer([:positive])}")
    control_name = String.to_atom("ccm_control_#{System.unique_integer([:positive])}")
    {:ok, registry} = Registry.start_link(name: registry_name, config: config)
    start_supervised!({ControlPlane, name: control_name, registry: registry})
    %{control: control_name, registry: registry}
  end

  test "creates, publishes, elects exactly one offer, and deletes idempotently", context do
    attributes = %{idempotency_key: "create-1", ram_bytes: 1024, vcpus: 1}
    assert {:ok, request} = ControlPlane.create_vm(context.control, attributes)
    assert {:ok, ^request} = ControlPlane.create_vm(context.control, attributes)

    assert {:ok, %{lifecycle_state: :placing}} =
             ControlPlane.publish(
               context.control,
               request.id,
               DateTime.add(DateTime.utc_now(), 30, :second)
             )

    key = {request.id, 1}
    expires_at = DateTime.add(DateTime.utc_now(), 60, :second)

    assert :ok =
             Registry.offer(context.registry, key, %{
               hsm_id: "hsm-b",
               reservation_id: "r-b",
               expires_at: expires_at,
               resources: %{projected_utilization: 0.4}
             })

    assert :ok =
             Registry.offer(context.registry, key, %{
               hsm_id: "hsm-a",
               reservation_id: "r-a",
               expires_at: expires_at,
               resources: %{projected_utilization: 0.4}
             })

    assert {:ok, %{elected_hsm_id: "hsm-a"}} =
             ControlPlane.elect(context.control, request.id, DateTime.utc_now())

    assert {:ok, %{lifecycle_state: :reserved}} = ControlPlane.get_vm(context.control, request.id)
    assert [_election, _publish, _create] = ControlPlane.operations(context.control, request.id)

    assert {:ok, %{lifecycle_state: :absent}} =
             ControlPlane.delete_vm(context.control, request.id, "delete-1")

    assert {:ok, %{lifecycle_state: :absent}} =
             ControlPlane.delete_vm(context.control, request.id, "delete-1")
  end

  test "rejects unknown requests and invalid VM attributes", %{control: control} do
    assert {:error, %{category: :validation}} = ControlPlane.get_vm(control, "missing")

    assert {:error, %{category: :validation}} =
             ControlPlane.create_vm(control, %{idempotency_key: "bad", ram_bytes: 0, vcpus: 1})
  end

  test "excludes expired offers and elects the remaining eligible HSM", context do
    assert {:ok, request} =
             ControlPlane.create_vm(context.control, %{
               idempotency_key: "expiry-#{System.unique_integer([:positive])}",
               ram_bytes: 1_024,
               vcpus: 1
             })

    deadline = DateTime.utc_now()
    assert {:ok, _} = ControlPlane.publish(context.control, request.id, deadline)
    key = {request.id, 1}

    assert :ok =
             Registry.offer(context.registry, key, %{
               hsm_id: "expired-hsm",
               reservation_id: "expired",
               expires_at: DateTime.add(deadline, -1, :second),
               resources: %{projected_utilization: 0.0}
             })

    assert :ok =
             Registry.offer(context.registry, key, %{
               hsm_id: "live-hsm",
               reservation_id: "live",
               expires_at: DateTime.add(deadline, 60, :second),
               resources: %{projected_utilization: 1.0}
             })

    assert {:ok, %{elected_hsm_id: "live-hsm"}} =
             ControlPlane.elect(context.control, request.id, deadline)
  end

  test "simultaneous CCM election attempts produce one winner", context do
    assert {:ok, request} =
             ControlPlane.create_vm(context.control, %{
               idempotency_key: "simultaneous-#{System.unique_integer([:positive])}",
               ram_bytes: 1_024,
               vcpus: 1
             })

    deadline = DateTime.add(DateTime.utc_now(), 30, :second)
    assert {:ok, _} = ControlPlane.publish(context.control, request.id, deadline)
    key = {request.id, 1}

    assert :ok =
             Registry.offer(context.registry, key, %{
               hsm_id: "winner",
               reservation_id: "winner-reservation",
               expires_at: DateTime.add(deadline, 30, :second),
               resources: %{projected_utilization: 0.1}
             })

    results =
      1..2
      |> Task.async_stream(
        fn _ -> ControlPlane.elect(context.control, request.id, deadline) end,
        ordered: false
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert [{:ok, %{elected_hsm_id: "winner"}}, {:error, %{category: :conflict}}] =
             Enum.sort_by(results, &match?({:error, _}, &1))
  end
end
