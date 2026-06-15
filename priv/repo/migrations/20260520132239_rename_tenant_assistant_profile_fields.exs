defmodule AgenticAssistantPlatformVe.Repo.Migrations.RenameTenantAssistantProfileFields do
  use Ecto.Migration

  def change do
    rename table(:tenant_assistant_profiles), :niche, to: :store_domain
    rename table(:tenant_assistant_profiles), :target_customers, to: :customer_segments
    rename table(:tenant_assistant_profiles), :customer_intents, to: :jobs_to_be_done
    rename table(:tenant_assistant_profiles), :preferred_terms, to: :language_guidance
    rename table(:tenant_assistant_profiles), :selection_heuristics, to: :selection_dimensions
    rename table(:tenant_assistant_profiles), :clarification_questions, to: :disambiguation_policy
    rename table(:tenant_assistant_profiles), :claims_to_avoid, to: :niche_boundaries
    rename table(:tenant_assistant_profiles), :notes, to: :operator_notes
  end
end
