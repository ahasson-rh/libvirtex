defmodule LibvirtexCore.Domain.LayoutsTest do
  use ExUnit.Case, async: true

  alias LibvirtexCore.Error
  alias LibvirtexCore.Domain.{Environment, VMLayoutEntry, VMLayoutPlan}

  test "validates environment and immutable plan identity" do
    assert {:ok, %Environment{name: "staging"}} = Environment.new(%{id: "e", name: "staging"})
    assert {:error, %Error{category: :validation}} = Environment.new(%{id: "", name: "staging"})

    assert {:ok, %VMLayoutPlan{version: 1}} =
             VMLayoutPlan.new(%{id: "p", environment_id: "e", version: 1, content_hash: "sha256"})

    assert {:error, %Error{category: :validation}} =
             VMLayoutPlan.new(%{id: "p", environment_id: "e", version: 0, content_hash: "sha256"})
  end

  test "validates layout-entry role and network mode" do
    assert {:ok, %VMLayoutEntry{network_mode: :static}} =
             VMLayoutEntry.new(%{
               id: "l",
               plan_id: "p",
               vm_name: "master-1",
               role: :master,
               network_mode: :static
             })

    assert {:error, %Error{category: :validation}} =
             VMLayoutEntry.new(%{
               id: "l",
               plan_id: "p",
               vm_name: "master-1",
               role: :master,
               network_mode: :invalid
             })

    assert {:error, %Error{category: :validation}} =
             VMLayoutEntry.new(%{id: "", plan_id: "p", vm_name: "master-1", role: :master})
  end
end
