defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddCerebrasGptOssLiveLlmModel do
  use Ecto.Migration

  def change do
    drop constraint(:widget_settings, :widget_settings_live_llm_model_check)

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check:
               "live_llm_model in ('cerebras/gpt-oss-120b', 'nvidia/nemotron-nano-9b-v2:free', 'openai/gpt-oss-20b:free', 'google/gemma-4-26b-a4b-it:free', 'openai/gpt-oss-120b:free')"
           )
  end
end
