defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateTenantAssistantProfiles do
  use Ecto.Migration

  def change do
    create table(:tenant_assistant_profiles) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :enabled, :boolean, null: false, default: false
      add :niche, :string
      add :target_customers, {:array, :string}, null: false, default: []
      add :customer_intents, {:array, :string}, null: false, default: []
      add :preferred_terms, {:array, :string}, null: false, default: []
      add :selection_heuristics, {:array, :string}, null: false, default: []
      add :clarification_questions, {:array, :string}, null: false, default: []
      add :claims_to_avoid, {:array, :string}, null: false, default: []
      add :notes, :text

      timestamps(type: :utc_datetime)
    end

    create unique_index(:tenant_assistant_profiles, [:tenant_id])
  end
end
