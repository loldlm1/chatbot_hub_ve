defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateIntegrationEvents do
  use Ecto.Migration

  def change do
    create table(:integration_events) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :api_key_id, references(:api_keys, on_delete: :nilify_all)

      add :connection_setting_id,
          references(:ecommerce_connection_settings, on_delete: :nilify_all)

      add :public_id, :string, null: false
      add :event_type, :string, null: false
      add :idempotency_key, :string, null: false
      add :source, :string, null: false
      add :source_store_id, :string, null: false
      add :external_id, :string
      add :sku, :string
      add :status, :string, null: false, default: "accepted"
      add :occurred_at, :utc_datetime, null: false
      add :received_at, :utc_datetime, null: false
      add :processed_at, :utc_datetime
      add :error_code, :string
      add :error_message, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:integration_events, [:public_id])

    create unique_index(:integration_events, [:tenant_id, :idempotency_key],
             name: :integration_events_tenant_idempotency_key_index
           )

    create index(:integration_events, [:tenant_id, :status])
    create index(:integration_events, [:tenant_id, :event_type])
    create index(:integration_events, [:tenant_id, :source, :source_store_id])
    create index(:integration_events, [:tenant_id, :connection_setting_id])
    create index(:integration_events, [:api_key_id])

    create constraint(
             :integration_events,
             :integration_events_event_type_check,
             check:
               "event_type IN ('catalog.sync_request', 'catalog.product_updated', 'catalog.product_deleted')"
           )

    create constraint(
             :integration_events,
             :integration_events_status_check,
             check:
               "status IN ('accepted', 'duplicate', 'processing', 'processed', 'failed', 'ignored')"
           )
  end
end
