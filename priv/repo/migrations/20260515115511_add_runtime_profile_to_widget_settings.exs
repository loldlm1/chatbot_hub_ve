defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddRuntimeProfileToWidgetSettings do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :runtime_profile, :string, null: false, default: "demo"
    end

    execute("""
    UPDATE widget_settings
    SET runtime_profile =
      CASE
        WHEN llm_mode = 'live_openrouter' THEN 'live_basic'
        ELSE 'demo'
      END
    """)

    create constraint(:widget_settings, :widget_settings_runtime_profile_check,
             check:
               "runtime_profile IN ('demo', 'live_basic', 'live_production_like', 'live_agentic')"
           )
  end
end
