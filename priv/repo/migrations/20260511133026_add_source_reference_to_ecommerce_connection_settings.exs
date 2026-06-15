defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddSourceReferenceToEcommerceConnectionSettings do
  use Ecto.Migration

  def change do
    alter table(:ecommerce_connection_settings) do
      add :source_store_id, :string
    end

    create index(:ecommerce_connection_settings, [:tenant_id, :provider, :source_store_id])

    create unique_index(
             :ecommerce_connection_settings,
             [:tenant_id, :provider, :source_store_id],
             name: :ecommerce_connection_settings_active_source_store_index,
             where: "status = 'active' AND source_store_id IS NOT NULL"
           )
  end
end
