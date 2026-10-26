defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAssistantRunAccounting do
  use Ecto.Migration

  def change do
    create table(:assistant_runs, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      # No detail foreign key: seven-day conversation pruning must preserve accounting.
      add :session_public_id, :text, null: false
      add :turn_public_id, :text, null: false
      add :attempt, :integer, null: false
      add :config_hash, :text, null: false
      add :status, :text, null: false, default: "running"
      add :tool_rounds, :integer, null: false, default: 0
      add :tool_calls, :integer, null: false, default: 0
      add :completed_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:assistant_runs, [:tenant_id, :turn_public_id, :attempt])
    create unique_index(:assistant_runs, [:id, :tenant_id])
    create index(:assistant_runs, [:inserted_at])

    create constraint(:assistant_runs, :assistant_run_bounds,
             check:
               "attempt BETWEEN 1 AND 1000 AND tool_rounds BETWEEN 0 AND 4 AND tool_calls BETWEEN 0 AND 20 AND status IN ('running','completed','failed','cancelled','ambiguous') AND config_hash ~ '^[a-f0-9]{64}$'"
           )

    create table(:assistant_run_requests, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :run_id,
          references(:assistant_runs,
            type: :uuid,
            with: [tenant_id: :tenant_id],
            on_delete: :delete_all
          ),
          null: false

      add :ordinal, :integer, null: false
      # Historical identity, not a credential or a cascading connection dependency.
      add :connection_id, :uuid, null: false
      add :provider, :text, null: false
      add :model, :text, null: false
      add :purpose, :text, null: false
      add :status, :text, null: false, default: "reserved"
      add :reason, :text
      add :input_tokens, :bigint
      add :output_tokens, :bigint
      add :total_tokens, :bigint
      add :cached_tokens, :bigint
      add :reasoning_tokens, :bigint
      add :provider_cost, :decimal
      # Unset until provider currency is verified; catalog estimates never enter this column.
      add :cost_currency, :text
      add :dispatched_at, :utc_datetime_usec
      add :completed_at, :utc_datetime_usec
      add :duration_ms, :bigint
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:assistant_run_requests, [:run_id, :ordinal])
    create index(:assistant_run_requests, [:tenant_id, :inserted_at])

    create constraint(:assistant_run_requests, :assistant_request_bounds,
             check:
               "ordinal BETWEEN 1 AND 8 AND purpose IN ('answer','summary') AND provider IN ('openai','openai_codex','openrouter') AND status IN ('reserved','dispatched','completed','failed','cancelled','ambiguous') AND model ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,159}$'"
           )

    create constraint(:assistant_run_requests, :assistant_request_usage,
             check:
               "(input_tokens IS NULL OR input_tokens >= 0) AND (output_tokens IS NULL OR output_tokens >= 0) AND (total_tokens IS NULL OR total_tokens >= 0) AND (cached_tokens IS NULL OR cached_tokens >= 0) AND (reasoning_tokens IS NULL OR reasoning_tokens >= 0) AND (provider_cost IS NULL OR (provider = 'openrouter' AND provider_cost >= 0)) AND (cost_currency IS NULL OR (cost_currency = 'USD' AND provider_cost IS NOT NULL)) AND (duration_ms IS NULL OR duration_ms >= 0)"
           )

    create constraint(:assistant_run_requests, :assistant_request_dispatch_evidence,
             check:
               "(status NOT IN ('dispatched','completed') OR dispatched_at IS NOT NULL) AND (status <> 'reserved' OR dispatched_at IS NULL) AND (dispatched_at IS NOT NULL OR (input_tokens IS NULL AND output_tokens IS NULL AND total_tokens IS NULL AND cached_tokens IS NULL AND reasoning_tokens IS NULL AND provider_cost IS NULL))"
           )
  end
end
