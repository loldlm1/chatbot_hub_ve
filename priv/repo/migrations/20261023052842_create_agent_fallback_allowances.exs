defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentFallbackAllowances do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :selected_provider, :string
    end

    create table(:agent_fallback_policies, primary_key: false) do
      add :tenant_id, references(:tenants, on_delete: :restrict), primary_key: true
      add :enabled, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec)
    end

    create table(:agent_allowance_buckets) do
      add :tenant_id, references(:tenants, on_delete: :restrict), null: false
      add :period, :date, null: false
      add :limit_micros, :bigint, null: false, default: 10_000_000
      add :spent_micros, :bigint, null: false, default: 0
      add :held_micros, :bigint, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_allowance_buckets, [:tenant_id, :period])

    create constraint(:agent_allowance_buckets, :agent_allowance_nonnegative,
             check: "limit_micros = 10000000 AND spent_micros >= 0 AND held_micros >= 0"
           )

    create table(:agent_provider_dispatches, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :run_id, references(:agent_runs, type: :uuid, on_delete: :restrict), null: false
      add :root_id, references(:agent_runs, type: :uuid, on_delete: :restrict), null: false
      add :invocation_id, :uuid, null: false
      add :attempt, :integer, null: false
      add :fence, :bigint, null: false
      add :permit_digest, :binary, null: false
      add :provider, :string, null: false

      add :connection_id, references(:agent_provider_connections, on_delete: :restrict),
        null: false

      add :auth_version, :integer, null: false
      add :selection_digest, :binary, null: false
      add :account_digest, :binary, null: false
      add :model, :string, null: false
      add :reasoning, :string
      add :lane, :string, null: false
      add :background, :boolean, null: false, default: false
      add :status, :string, null: false, default: "prepared"
      add :permit_until, :utc_datetime_usec, null: false
      add :generation_id, :string
      add :outcome, :string
      add :request_digest, :binary
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_provider_dispatches, [:invocation_id, :attempt])
    create index(:agent_provider_dispatches, [:status, :permit_until])
    create index(:agent_provider_dispatches, [:root_id, :invocation_id])

    create constraint(:agent_provider_dispatches, :agent_dispatch_state,
             check:
               "status IN ('prepared','in_flight','unknown','finished','released') AND provider IN ('openai','openrouter') AND lane IN ('storefront','admin') AND attempt IN (1,2)"
           )

    create table(:agent_fallback_reservations, primary_key: false) do
      add :dispatch_id, references(:agent_provider_dispatches, type: :uuid, on_delete: :restrict),
        primary_key: true

      add :bucket_id, references(:agent_allowance_buckets, on_delete: :restrict), null: false
      add :reserved_micros, :bigint, null: false
      add :actual_micros, :bigint
      add :status, :string, null: false, default: "held"
      add :encrypted_credentials, :binary
      add :pricing, :map, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:agent_fallback_reservations, [:status, :bucket_id])

    create constraint(:agent_fallback_reservations, :agent_reservation_state,
             check:
               "reserved_micros >= 0 AND (actual_micros IS NULL OR actual_micros >= 0) AND status IN ('held','settled','released')"
           )
  end
end
