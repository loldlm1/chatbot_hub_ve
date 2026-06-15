defmodule AgenticAssistantPlatformVe.Repo.Migrations.ConsolidateAccountsUsersToOwner do
  use Ecto.Migration

  def up do
    execute("""
    DO $$
    DECLARE
      admin_count bigint;
      viewer_count bigint;
    BEGIN
      SELECT
        count(*) FILTER (WHERE role = 'admin'),
        count(*) FILTER (WHERE role = 'viewer')
      INTO admin_count, viewer_count
      FROM accounts_users;

      RAISE NOTICE
        'Consolidating accounts_users roles: admin_count=%, viewer_count=%',
        admin_count,
        viewer_count;
    END
    $$;
    """)

    drop constraint(:accounts_users, :accounts_users_role_check)

    execute("""
    UPDATE accounts_users
    SET role = 'owner'
    WHERE role IN ('admin', 'viewer')
    """)

    alter table(:accounts_users) do
      modify :role, :string, null: false, default: "owner"
    end

    create constraint(:accounts_users, :accounts_users_role_check, check: "role = 'owner'")
  end

  def down do
    drop constraint(:accounts_users, :accounts_users_role_check)

    alter table(:accounts_users) do
      modify :role, :string, null: false, default: "viewer"
    end

    create constraint(:accounts_users, :accounts_users_role_check,
             check: "role IN ('owner', 'admin', 'viewer')"
           )

    # Historical admin/viewer assignments were intentionally consolidated and
    # cannot be reconstructed; rolled-back rows remain owners.
  end
end
