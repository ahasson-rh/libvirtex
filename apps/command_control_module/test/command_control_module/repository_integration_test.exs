defmodule CommandControlModule.RepositoryIntegrationTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias CommandControlModule.Repo
  alias CommandControlModule.Persistence.{Environment, PlanDeployment, VMLayoutPlan}

  @moduletag :database

  setup_all do
    {:ok, _} = Repo.start_link()
    Ecto.Migrator.run(Repo, :up, all: true)
    :ok
  end

  test "a fresh migrated database enforces immutable plan and active-deployment constraints" do
    environment =
      Repo.insert!(
        Environment.changeset(%Environment{}, %{
          name: "phase-1-test-#{System.unique_integer([:positive])}"
        })
      )

    plan =
      Repo.insert!(
        VMLayoutPlan.changeset(%VMLayoutPlan{}, %{
          environment_id: environment.id,
          version: 1,
          content_hash: "phase-1-hash"
        })
      )

    assert {:ok, deployment} =
             Repo.insert(
               PlanDeployment.changeset(%PlanDeployment{}, %{
                 environment_id: environment.id,
                 plan_id: plan.id,
                 state: "active"
               })
             )

    on_exit(fn ->
      Repo.delete!(deployment)
      Repo.delete!(plan)
      Repo.delete!(environment)
    end)

    assert {:error, changeset} =
             Repo.insert(
               PlanDeployment.changeset(%PlanDeployment{}, %{
                 environment_id: environment.id,
                 plan_id: plan.id,
                 state: "deploying"
               })
             )

    assert {:environment_id, {"has already been taken", _}} =
             List.keyfind(changeset.errors, :environment_id, 0)

    assert_raise Postgrex.Error, fn ->
      Repo.update_all(from(plan_row in VMLayoutPlan, where: plan_row.id == ^plan.id),
        set: [content_hash: "changed"]
      )
    end
  end
end
