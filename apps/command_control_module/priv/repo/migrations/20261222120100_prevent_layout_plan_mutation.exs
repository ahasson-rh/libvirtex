defmodule CommandControlModule.Repo.Migrations.PreventLayoutPlanMutation do
  use Ecto.Migration

  def up do
    execute """
    CREATE FUNCTION prevent_layout_plan_mutation() RETURNS trigger AS $$
    BEGIN
      RAISE EXCEPTION 'immutable layout plans cannot be updated';
    END;
    $$ LANGUAGE plpgsql;
    """

    execute """
    CREATE TRIGGER vm_layout_plans_immutable
    BEFORE UPDATE ON vm_layout_plans
    FOR EACH ROW EXECUTE FUNCTION prevent_layout_plan_mutation();
    """

    execute """
    CREATE TRIGGER vm_layout_entries_immutable
    BEFORE UPDATE ON vm_layout_entries
    FOR EACH ROW EXECUTE FUNCTION prevent_layout_plan_mutation();
    """
  end

  def down do
    execute "DROP TRIGGER vm_layout_entries_immutable ON vm_layout_entries"
    execute "DROP TRIGGER vm_layout_plans_immutable ON vm_layout_plans"
    execute "DROP FUNCTION prevent_layout_plan_mutation()"
  end
end
