defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateSharedRateLimitCounters do
  use Ecto.Migration

  def up do
    create table(:rate_limit_counters, primary_key: false) do
      add :key, :binary, primary_key: true
      add :hits, :integer, null: false
      add :expires_at, :utc_datetime_usec, null: false
    end

    create constraint(:rate_limit_counters, :rate_limit_counters_hits_check, check: "hits > 0")
    create index(:rate_limit_counters, [:expires_at])
  end

  def down do
    drop_if_exists table(:rate_limit_counters)
  end
end
