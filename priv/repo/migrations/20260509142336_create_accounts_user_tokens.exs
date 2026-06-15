defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAccountsUserTokens do
  use Ecto.Migration

  def change do
    create table(:accounts_user_tokens) do
      add :accounts_user_id, references(:accounts_users, on_delete: :delete_all), null: false
      add :token, :binary, null: false
      add :context, :string, null: false
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:accounts_user_tokens, [:context, :token])
    create index(:accounts_user_tokens, [:accounts_user_id])
    create index(:accounts_user_tokens, [:expires_at])
  end
end
