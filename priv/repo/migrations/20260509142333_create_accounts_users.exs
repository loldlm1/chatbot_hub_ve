defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAccountsUsers do
  use Ecto.Migration

  def change do
    create table(:accounts_users) do
      add :email, :citext, null: false
      add :hashed_password, :string, null: false
      add :role, :string, null: false, default: "viewer"
      add :status, :string, null: false, default: "active"
      add :activated_at, :utc_datetime
      add :last_login_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:accounts_users, [:email])
    create index(:accounts_users, [:role])
    create index(:accounts_users, [:status])

    create constraint(:accounts_users, :accounts_users_role_check,
             check: "role IN ('owner', 'admin', 'viewer')"
           )

    create constraint(:accounts_users, :accounts_users_status_check,
             check: "status IN ('active', 'disabled')"
           )
  end
end
