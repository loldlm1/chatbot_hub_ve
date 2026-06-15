defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddLiveLlmSettingsToWidgetSettings do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :llm_mode, :string, null: false, default: "fake"

      add :live_llm_model, :string,
        null: false,
        default: "openai/gpt-oss-120b:free"

      add :live_llm_daily_attempt_limit, :integer, null: false, default: 3
    end

    create constraint(:widget_settings, :widget_settings_llm_mode_check,
             check: "llm_mode in ('fake', 'live_openrouter')"
           )

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check:
               "live_llm_model in ('openai/gpt-oss-20b:free', 'google/gemma-4-26b-a4b-it:free', 'openai/gpt-oss-120b:free')"
           )

    create constraint(:widget_settings, :widget_settings_live_llm_daily_attempt_limit_check,
             check: "live_llm_daily_attempt_limit between 1 and 1000"
           )
  end
end
