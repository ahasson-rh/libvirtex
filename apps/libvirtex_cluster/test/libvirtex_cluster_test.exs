defmodule LibvirtexClusterTest do
  use ExUnit.Case, async: false

  alias LibvirtexCluster.{Application, Config, MnesiaStore}

  test "rejects incomplete distributed startup configuration" do
    assert {:error, %{category: :validation}} =
             Config.new(%{
               role: :hsm,
               mnesia_dir: "/var/lib/libvirtex/mnesia",
               node_name: "hsm-1@host.example.net"
             })
  end

  test "permits explicit local test configuration" do
    assert {:ok, %{node_name: nil, seed_nodes: []}} =
             Config.new(%{role: :ccm, mnesia_dir: "/tmp/mnesia"})
  end

  test "rejects invalid roles and absent persistent state directories" do
    assert {:error, %{category: :validation}} =
             Config.new(%{role: :agent, mnesia_dir: "/tmp/mnesia"})

    assert {:error, %{category: :validation}} = Config.new(%{role: :ccm})
  end

  test "builds an explicit EPMD topology from the inventory seed list" do
    {:ok, config} = Config.new(%{role: :ccm, mnesia_dir: "/tmp/mnesia"})

    assert [libvirtex: [strategy: Cluster.Strategy.Epmd, config: [hosts: []]]] =
             Config.topology(config)
  end

  test "keeps bootstrap opt-in in the runtime configuration" do
    assert {:ok, %{bootstrap?: true}} =
             Config.new(%{role: :ccm, mnesia_dir: "/tmp/mnesia", bootstrap?: true})

    assert {:error, %{category: :validation}} =
             Config.new(%{role: :ccm, mnesia_dir: "/tmp/mnesia", bootstrap?: :yes})

    assert {:error, %{category: :validation}} =
             Config.new(%{role: :hsm, mnesia_dir: "/tmp/mnesia", bootstrap?: true})
  end

  test "selects bootstrap, local recovery, or peer rejoin without inventing a new HSM schema" do
    {:ok, ccm} = Config.new(%{role: :ccm, mnesia_dir: "/tmp/mnesia", bootstrap?: true})
    {:ok, hsm} = Config.new(%{role: :hsm, mnesia_dir: "/tmp/mnesia"})

    assert :bootstrap =
             MnesiaStore.recovery_mode(ccm, mnesia_running?: false, schema_present?: false)

    assert :join = MnesiaStore.recovery_mode(hsm, mnesia_running?: false, schema_present?: false)

    assert :recover_local =
             MnesiaStore.recovery_mode(hsm, mnesia_running?: false, schema_present?: true)
  end

  test "starts an empty supervised application when no runtime cluster is configured" do
    if supervisor = Process.whereis(LibvirtexCluster.Supervisor), do: Supervisor.stop(supervisor)

    assert {:ok, supervisor} = Application.start(:normal, [])
    assert Process.alive?(supervisor)
    Supervisor.stop(supervisor)
  end

  test "refuses to start with an invalid runtime cluster contract" do
    Elixir.Application.put_env(:libvirtex_cluster, :runtime_config, %{role: :invalid})
    on_exit(fn -> Elixir.Application.delete_env(:libvirtex_cluster, :runtime_config) end)

    assert {:error, %{category: :validation}} = Application.start(:normal, [])
  end
end
