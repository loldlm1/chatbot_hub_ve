defmodule AgenticAssistantPlatformVe.Repo.Migrations.SimplifyTenantOrganizationOwnership do
  use Ecto.Migration

  def change do
    execute("SET LOCAL lock_timeout = '5s'", "SET LOCAL lock_timeout = '5s'")

    alter table(:tenants) do
      add :organization_id, references(:organizations, on_delete: :nilify_all)
    end

    create index(:tenants, [:organization_id])
    # Obsolete overlapping memberships and duplicate Assistant profiles are
    # removed by the terminal retirement migration after their callers convert.
  end
end
