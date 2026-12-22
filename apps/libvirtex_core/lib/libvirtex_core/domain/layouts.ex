defmodule LibvirtexCore.Domain.Environment do
  @moduledoc "A named, administrator-owned collection of VM layout plans."

  alias LibvirtexCore.Error

  @enforce_keys [:id, :name]
  defstruct [:id, :name, :description]

  @spec new(map()) :: {:ok, t()} | {:error, Error.t()}
  def new(%{id: id, name: name} = attributes)
      when is_binary(id) and is_binary(name) and id != "" and name != "" do
    {:ok, struct(__MODULE__, attributes)}
  end

  def new(_),
    do: {:error, Error.new(:validation, "environment id and name must be non-empty strings")}

  @type t :: %__MODULE__{id: String.t(), name: String.t(), description: String.t() | nil}
end

defmodule LibvirtexCore.Domain.VMLayoutPlan do
  @moduledoc "An immutable versioned VM layout for an environment."

  alias LibvirtexCore.Error

  @enforce_keys [:id, :environment_id, :version, :content_hash]
  defstruct [:id, :environment_id, :version, :content_hash, :inventory_snapshot, entries: []]

  @spec new(map()) :: {:ok, t()} | {:error, Error.t()}
  def new(
        %{id: id, environment_id: environment_id, version: version, content_hash: hash} =
          attributes
      )
      when is_binary(id) and id != "" and is_binary(environment_id) and environment_id != "" and
             is_integer(version) and version > 0 and is_binary(hash) and hash != "" do
    {:ok, struct(__MODULE__, attributes)}
  end

  def new(_),
    do:
      {:error,
       Error.new(
         :validation,
         "plan requires id, environment_id, positive version, and content_hash"
       )}

  @type t :: %__MODULE__{
          id: String.t(),
          environment_id: String.t(),
          version: pos_integer(),
          content_hash: String.t(),
          inventory_snapshot: map() | nil,
          entries: [VMLayoutEntry.t()]
        }
end

defmodule LibvirtexCore.Domain.VMLayoutEntry do
  @moduledoc "One desired VM placement and network intent in an immutable plan."

  alias LibvirtexCore.Error

  @enforce_keys [:id, :plan_id, :vm_name, :role]
  defstruct [
    :id,
    :plan_id,
    :vm_name,
    :role,
    :hypervisor_id,
    :requested_address,
    :fqdn,
    network_mode: :dynamic
  ]

  @spec new(map()) :: {:ok, t()} | {:error, Error.t()}
  def new(%{id: id, plan_id: plan_id, vm_name: name, role: role} = attributes)
      when is_binary(id) and id != "" and is_binary(plan_id) and plan_id != "" and is_binary(name) and
             name != "" and role in [:master, :worker, :infra] do
    entry = struct(__MODULE__, attributes)

    if entry.network_mode in [:dynamic, :static] do
      {:ok, entry}
    else
      {:error, Error.new(:validation, "network_mode must be dynamic or static")}
    end
  end

  def new(_), do: {:error, Error.new(:validation, "layout entry has invalid required fields")}

  @type t :: %__MODULE__{
          id: String.t(),
          plan_id: String.t(),
          vm_name: String.t(),
          role: :master | :worker | :infra,
          hypervisor_id: String.t() | nil,
          requested_address: String.t() | nil,
          fqdn: String.t() | nil,
          network_mode: :dynamic | :static
        }
end

defmodule LibvirtexCore.Domain.PlanDeployment do
  @moduledoc "The state of applying a plan to an environment."

  @enforce_keys [:id, :environment_id, :plan_id]
  defstruct [:id, :environment_id, :plan_id, :error, state: :pending]

  @type state :: :pending | :deploying | :active | :failed | :rolling_back | :rolled_back
  @type t :: %__MODULE__{
          id: String.t(),
          environment_id: String.t(),
          plan_id: String.t(),
          state: state(),
          error: term() | nil
        }
end

defmodule LibvirtexCore.Domain.PlanAddressReservation do
  @moduledoc "A plan-owned IPAM reservation, retained while its plan is retained."

  @enforce_keys [:id, :plan_id, :layout_entry_id, :subnet_id, :idempotency_key]
  defstruct [
    :id,
    :plan_id,
    :layout_entry_id,
    :subnet_id,
    :requested_address,
    :provider_ref,
    :error,
    :idempotency_key,
    state: :pending
  ]

  @type state :: :pending | :reserved | :release_pending | :released | :failed
  @type t :: %__MODULE__{
          id: String.t(),
          plan_id: String.t(),
          layout_entry_id: String.t(),
          subnet_id: String.t(),
          requested_address: String.t() | nil,
          provider_ref: term() | nil,
          idempotency_key: String.t(),
          state: state(),
          error: term() | nil
        }
end
