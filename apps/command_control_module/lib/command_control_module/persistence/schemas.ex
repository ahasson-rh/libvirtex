defmodule CommandControlModule.Persistence.InventorySnapshot do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "inventory_snapshots" do
    field(:content_hash, :string)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(snapshot, attributes),
    do:
      snapshot
      |> cast(attributes, [:content_hash])
      |> validate_required([:content_hash])
      |> unique_constraint(:content_hash)
end

defmodule CommandControlModule.Persistence.Hypervisor do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "hypervisors" do
    belongs_to(:inventory_snapshot, CommandControlModule.Persistence.InventorySnapshot,
      type: Ecto.UUID
    )

    field(:hypervisor_key, :string)
    field(:node_name, :string)
    field(:address, :string)
    field(:ram_bytes, :integer)
    field(:vcpus, :integer)
    field(:ipam_subnet_id, :string)
    field(:labels, :map, default: %{})
    field(:capabilities, {:array, :string}, default: [])
    field(:state, :string, default: "disabled")
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(hypervisor, attributes) do
    hypervisor
    |> cast(attributes, [
      :inventory_snapshot_id,
      :hypervisor_key,
      :node_name,
      :address,
      :ram_bytes,
      :vcpus,
      :ipam_subnet_id,
      :labels,
      :capabilities,
      :state
    ])
    |> validate_required([
      :inventory_snapshot_id,
      :hypervisor_key,
      :node_name,
      :address,
      :ram_bytes,
      :vcpus,
      :ipam_subnet_id,
      :state
    ])
    |> validate_number(:ram_bytes, greater_than: 0)
    |> validate_number(:vcpus, greater_than: 0)
    |> unique_constraint(:hypervisor_key)
    |> foreign_key_constraint(:inventory_snapshot_id)
  end
end

defmodule CommandControlModule.Persistence.Environment do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "environments" do
    field(:name, :string)
    field(:description, :string)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(environment, attributes),
    do:
      environment
      |> cast(attributes, [:name, :description])
      |> validate_required([:name])
      |> unique_constraint(:name)
end

defmodule CommandControlModule.Persistence.VMLayoutPlan do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "vm_layout_plans" do
    belongs_to(:environment, CommandControlModule.Persistence.Environment, type: Ecto.UUID)
    field(:version, :integer)
    field(:content_hash, :string)
    field(:inventory_snapshot, :map, default: %{})
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(plan, attributes) do
    plan
    |> cast(attributes, [:environment_id, :version, :content_hash, :inventory_snapshot])
    |> validate_required([:environment_id, :version, :content_hash])
    |> validate_number(:version, greater_than: 0)
    |> unique_constraint(:version, name: :vm_layout_plans_environment_version_index)
    |> unique_constraint(:content_hash, name: :vm_layout_plans_environment_hash_index)
    |> foreign_key_constraint(:environment_id)
  end
end

defmodule CommandControlModule.Persistence.PlanDeployment do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "plan_deployments" do
    belongs_to(:environment, CommandControlModule.Persistence.Environment, type: Ecto.UUID)
    belongs_to(:plan, CommandControlModule.Persistence.VMLayoutPlan, type: Ecto.UUID)
    field(:state, :string)
    field(:error, :map)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(deployment, attributes) do
    deployment
    |> cast(attributes, [:environment_id, :plan_id, :state, :error])
    |> validate_required([:environment_id, :plan_id, :state])
    |> validate_inclusion(:state, [
      "pending",
      "deploying",
      "active",
      "failed",
      "rolling_back",
      "rolled_back"
    ])
    |> unique_constraint(:environment_id, name: :one_active_plan_deployment_per_environment)
    |> foreign_key_constraint(:environment_id)
    |> foreign_key_constraint(:plan_id)
  end
end

defmodule CommandControlModule.Persistence.VMRequest do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "vm_requests" do
    field(:idempotency_key, :string)
    field(:workload_id, :string)
    field(:role, :string)
    field(:ram_bytes, :integer)
    field(:vcpus, :integer)
    field(:desired_state, :string)
    field(:lifecycle_state, :string)
    field(:network, :map)
    field(:image, :map)
    field(:failure, :map)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(request, attributes) do
    request
    |> cast(attributes, [
      :id,
      :idempotency_key,
      :workload_id,
      :role,
      :ram_bytes,
      :vcpus,
      :desired_state,
      :lifecycle_state,
      :network,
      :image,
      :failure
    ])
    |> validate_required([
      :id,
      :idempotency_key,
      :role,
      :ram_bytes,
      :vcpus,
      :desired_state,
      :lifecycle_state
    ])
    |> validate_number(:ram_bytes, greater_than: 0)
    |> validate_number(:vcpus, greater_than: 0)
    |> validate_inclusion(:role, ["master", "worker", "infra"])
    |> validate_inclusion(:desired_state, ["running", "absent"])
    |> validate_inclusion(
      :lifecycle_state,
      Enum.map(
        ~w(requested placing reserved ip_reserved provisioning running unknown deleting absent failed),
        & &1
      )
    )
    |> unique_constraint(:idempotency_key, name: :vm_requests_idempotency_key_index)
  end
end

defmodule CommandControlModule.Persistence.Operation do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "operations" do
    belongs_to(:vm_request, CommandControlModule.Persistence.VMRequest, type: Ecto.UUID)
    field(:idempotency_key, :string)
    field(:step, :string)
    field(:state, :string)
    field(:retry_count, :integer, default: 0)
    field(:error, :map)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(operation, attributes) do
    operation
    |> cast(attributes, [
      :id,
      :vm_request_id,
      :idempotency_key,
      :step,
      :state,
      :retry_count,
      :error
    ])
    |> validate_required([:id, :idempotency_key, :step, :state])
    |> validate_number(:retry_count, greater_than_or_equal_to: 0)
    |> validate_inclusion(:state, ["pending", "running", "completed", "failed"])
    |> unique_constraint(:idempotency_key, name: :operations_idempotency_key_index)
    |> foreign_key_constraint(:vm_request_id)
  end
end

defmodule CommandControlModule.Persistence.VMPlacement do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "vm_placements" do
    belongs_to(:vm_request, CommandControlModule.Persistence.VMRequest, type: Ecto.UUID)
    field(:hypervisor_key, :string)
    field(:reservation_id, :string)
    field(:generation, :integer)
    field(:lease_ref, :string)
    field(:state, :string)
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(placement, attributes) do
    placement
    |> cast(attributes, [
      :id,
      :vm_request_id,
      :hypervisor_key,
      :reservation_id,
      :generation,
      :lease_ref,
      :state
    ])
    |> validate_required([
      :id,
      :vm_request_id,
      :hypervisor_key,
      :reservation_id,
      :generation,
      :state
    ])
    |> validate_number(:generation, greater_than: 0)
    |> validate_inclusion(:state, [
      "elected",
      "reserved",
      "provisioning",
      "running",
      "deleting",
      "absent",
      "failed"
    ])
    |> unique_constraint(:vm_request_id, name: :vm_placements_vm_request_id_index)
    |> foreign_key_constraint(:vm_request_id)
  end
end

defmodule CommandControlModule.Persistence.OperatorAudit do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "operator_audits" do
    field(:actor, :string)
    field(:action, :string)
    field(:subject_type, :string)
    field(:subject_id, Ecto.UUID)
    field(:details, :map, default: %{})
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(audit, attributes) do
    audit
    |> cast(attributes, [:id, :actor, :action, :subject_type, :subject_id, :details])
    |> validate_required([:id, :actor, :action, :subject_type])
  end
end
