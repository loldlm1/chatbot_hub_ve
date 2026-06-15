defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateCatalogProducts do
  use Ecto.Migration

  def change do
    create table(:catalog_products) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :ecommerce_connection_setting_id,
          references(:ecommerce_connection_settings, on_delete: :delete_all),
          null: false

      add :contract_version, :string, null: false
      add :external_id, :string, null: false
      add :sku, :string
      add :variant_ids, {:array, :string}, null: false, default: []
      add :locale, :string
      add :slug, :string
      add :name, :string, null: false
      add :description, :text
      add :categories, {:array, :string}, null: false, default: []
      add :tags, {:array, :string}, null: false, default: []
      add :options, :map, null: false, default: fragment("'{}'::jsonb")
      add :source_status, :string, null: false
      add :catalog_status, :string, null: false, default: "active"
      add :purchasable, :boolean
      add :in_stock, :boolean
      add :currency, :string
      add :price_min, :decimal
      add :price_max, :decimal
      add :popularity_score, :decimal
      add :provider_updated_at, :utc_datetime, null: false
      add :source_checksum, :string, null: false
      add :searchable_text, :text, null: false, default: ""
      add :image_urls, {:array, :string}, null: false, default: []
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :last_seen_at, :utc_datetime, null: false
      add :synced_at, :utc_datetime, null: false
      add :embedding_status, :string, null: false, default: "deferred"

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :catalog_products,
             [:tenant_id, :ecommerce_connection_setting_id, :external_id],
             name: :catalog_products_tenant_connection_external_id_index
           )

    create index(:catalog_products, [:tenant_id, :catalog_status])
    create index(:catalog_products, [:tenant_id, :sku])
    create index(:catalog_products, [:tenant_id, :provider_updated_at])
    create index(:catalog_products, [:tenant_id, :source_checksum])
    create index(:catalog_products, [:ecommerce_connection_setting_id])

    execute(
      "CREATE INDEX catalog_products_searchable_text_trgm_index ON catalog_products USING gin (searchable_text gin_trgm_ops)",
      "DROP INDEX catalog_products_searchable_text_trgm_index"
    )

    create constraint(:catalog_products, :catalog_products_catalog_status_check,
             check: "catalog_status IN ('active', 'unavailable', 'deleted')"
           )

    create constraint(:catalog_products, :catalog_products_embedding_status_check,
             check: "embedding_status IN ('deferred', 'pending', 'ready', 'failed')"
           )
  end
end
