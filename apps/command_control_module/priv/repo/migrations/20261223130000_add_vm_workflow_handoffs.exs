defmodule CommandControlModule.Repo.Migrations.AddVMWorkflowHandoffs do
  use Ecto.Migration

  def change do
    create table(:vm_placements, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :vm_request_id, references(:vm_requests, type: :uuid, on_delete: :restrict), null: false
      add :hypervisor_key, :string, null: false
      add :reservation_id, :string, null: false
      add :generation, :integer, null: false
      add :lease_ref, :string
      add :state, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:vm_placements, [:vm_request_id], name: :vm_placements_vm_request_id_index)
  end
end
