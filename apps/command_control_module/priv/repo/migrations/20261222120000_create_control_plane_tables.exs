defmodule CommandControlModule.Repo.Migrations.CreateControlPlaneTables do
  use Ecto.Migration

  def change do
    create table(:inventory_snapshots, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :content_hash, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:inventory_snapshots, [:content_hash], name: :inventory_snapshots_content_hash_index)

    create table(:hypervisors, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :inventory_snapshot_id, references(:inventory_snapshots, type: :uuid, on_delete: :restrict), null: false
      add :hypervisor_key, :string, null: false
      add :node_name, :string, null: false
      add :address, :string, null: false
      add :ram_bytes, :bigint, null: false
      add :vcpus, :integer, null: false
      add :ipam_subnet_id, :string, null: false
      add :labels, :map, null: false, default: %{}
      add :capabilities, {:array, :string}, null: false, default: []
      add :state, :string, null: false, default: "disabled"
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:hypervisors, [:hypervisor_key], name: :hypervisors_hypervisor_key_index)

    create table(:operator_audits, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :actor, :string, null: false
      add :action, :string, null: false
      add :subject_type, :string, null: false
      add :subject_id, :uuid
      add :details, :map, null: false, default: %{}
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create table(:vm_requests, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :idempotency_key, :string, null: false
      add :workload_id, :string
      add :role, :string, null: false
      add :ram_bytes, :bigint, null: false
      add :vcpus, :integer, null: false
      add :desired_state, :string, null: false
      add :lifecycle_state, :string, null: false
      add :network, :map
      add :image, :map
      add :failure, :map
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:vm_requests, [:idempotency_key], name: :vm_requests_idempotency_key_index)

    create table(:operations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :vm_request_id, references(:vm_requests, type: :uuid, on_delete: :restrict)
      add :idempotency_key, :string, null: false
      add :step, :string, null: false
      add :state, :string, null: false
      add :retry_count, :integer, null: false, default: 0
      add :error, :map
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:operations, [:idempotency_key], name: :operations_idempotency_key_index)

    create table(:ip_leases, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :vm_request_id, references(:vm_requests, type: :uuid, on_delete: :restrict)
      add :hypervisor_id, references(:hypervisors, type: :uuid, on_delete: :restrict), null: false
      add :provider_ref, :string, null: false
      add :address, :string, null: false
      add :prefix, :integer, null: false
      add :network, :string
      add :subnet_id, :string, null: false
      add :state, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:ip_leases, [:provider_ref], name: :ip_leases_provider_ref_index)

    create table(:dns_records, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :vm_request_id, references(:vm_requests, type: :uuid, on_delete: :restrict), null: false
      add :fqdn, :string, null: false
      add :address, :string, null: false
      add :zone, :string, null: false
      add :provider_ref, :string
      add :state, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:dns_records, [:fqdn], name: :dns_records_fqdn_index)

    create table(:environments, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :name, :string, null: false
      add :description, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:environments, [:name], name: :environments_name_index)

    create table(:vm_layout_plans, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :environment_id, references(:environments, type: :uuid, on_delete: :restrict), null: false
      add :version, :integer, null: false
      add :content_hash, :string, null: false
      add :inventory_snapshot, :map, null: false, default: %{}
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:vm_layout_plans, [:environment_id, :version], name: :vm_layout_plans_environment_version_index)
    create unique_index(:vm_layout_plans, [:environment_id, :content_hash], name: :vm_layout_plans_environment_hash_index)

    create table(:vm_layout_entries, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :plan_id, references(:vm_layout_plans, type: :uuid, on_delete: :restrict), null: false
      add :vm_name, :string, null: false
      add :role, :string, null: false
      add :hypervisor_id, references(:hypervisors, type: :uuid, on_delete: :restrict)
      add :requested_address, :string
      add :fqdn, :string
      add :network_mode, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:vm_layout_entries, [:plan_id, :vm_name], name: :vm_layout_entries_plan_vm_name_index)

    create table(:plan_deployments, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :environment_id, references(:environments, type: :uuid, on_delete: :restrict), null: false
      add :plan_id, references(:vm_layout_plans, type: :uuid, on_delete: :restrict), null: false
      add :state, :string, null: false
      add :error, :map
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:plan_deployments, [:environment_id], where: "state IN ('pending', 'deploying', 'active', 'rolling_back')", name: :one_active_plan_deployment_per_environment)

    create table(:plan_address_reservations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :plan_id, references(:vm_layout_plans, type: :uuid, on_delete: :restrict), null: false
      add :layout_entry_id, references(:vm_layout_entries, type: :uuid, on_delete: :restrict), null: false
      add :subnet_id, :string, null: false
      add :requested_address, :string
      add :provider_ref, :string
      add :idempotency_key, :string, null: false
      add :state, :string, null: false
      add :error, :map
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:plan_address_reservations, [:idempotency_key], name: :plan_address_reservations_idempotency_key_index)
  end
end
