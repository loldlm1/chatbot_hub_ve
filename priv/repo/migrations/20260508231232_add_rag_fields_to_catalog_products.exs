defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddRagFieldsToCatalogProducts do
  use Ecto.Migration

  def change do
    alter table(:catalog_products) do
      add :url, :text
      add :embedding, :vector, size: 384
      add :embedding_model, :string
      add :embedding_dimensions, :integer
      add :embedding_text_hash, :binary
      add :embedded_at, :utc_datetime
      add :embedding_error, :string
    end

    create index(:catalog_products, [:tenant_id, :embedding_status])
    create index(:catalog_products, [:tenant_id, :embedding_model])

    create constraint(:catalog_products, :catalog_products_embedding_dimensions_positive_check,
             check: "embedding_dimensions IS NULL OR embedding_dimensions > 0"
           )
  end
end
