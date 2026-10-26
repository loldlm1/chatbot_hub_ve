defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddLiveAcceptanceSpendingLedger do
  use Ecto.Migration

  def change do
    execute("SET LOCAL lock_timeout = '5s'", "SET LOCAL lock_timeout = '5s'")

    create table(:assistant_live_budgets, primary_key: false) do
      add :id, :string, primary_key: true, size: 160
      add :tenant_id, references(:tenants, on_delete: :restrict), null: false
      add :limit_usd, :decimal, precision: 18, scale: 9, null: false
      add :policy_hash, :string, size: 64, null: false
      add :halted, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:assistant_live_budgets, [:tenant_id])

    create constraint(:assistant_live_budgets, :live_budget_limit,
             check:
               "limit_usd > 0 AND limit_usd <= 1 AND id ~ '^[A-Za-z0-9_-]{8,160}$' AND policy_hash ~ '^[a-f0-9]{64}$'"
           )

    # Independent of 90-day run pruning: no credential or conversation detail.
    create table(:assistant_live_charges, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :budget_id, references(:assistant_live_budgets, type: :string, on_delete: :restrict),
        null: false

      add :reserved_usd, :decimal, precision: 18, scale: 9, null: false
      add :reported_usd, :decimal
      timestamps(type: :utc_datetime_usec)
    end

    create index(:assistant_live_charges, [:budget_id])

    create constraint(:assistant_live_charges, :live_charge_money,
             check: "reserved_usd = 0.1 AND (reported_usd IS NULL OR reported_usd >= 0)"
           )
  end
end
