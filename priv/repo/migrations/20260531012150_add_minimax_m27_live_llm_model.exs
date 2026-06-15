defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddMinimaxM27LiveLlmModel do
  use Ecto.Migration

  @previous_live_models [
    "deepseek/deepseek-v4-flash",
    "google/gemini-3.1-flash-lite",
    "cerebras/gpt-oss-120b",
    "nvidia/nemotron-nano-9b-v2:free",
    "openai/gpt-oss-20b:free",
    "google/gemma-4-26b-a4b-it:free",
    "openai/gpt-oss-120b:free",
    "openai/gpt-oss-20b",
    "google/gemma-4-26b-a4b-it",
    "openai/gpt-oss-120b",
    "google/gemma-4-31b-it"
  ]

  @minimax_live_models ["minimax/minimax-m2.7" | @previous_live_models]

  def up do
    replace_live_llm_model_check(@minimax_live_models)
  end

  def down do
    replace_live_llm_model_check(@previous_live_models)
  end

  defp replace_live_llm_model_check(models) do
    drop constraint(:widget_settings, :widget_settings_live_llm_model_check)

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check: "live_llm_model in (#{quoted_models(models)})"
           )
  end

  defp quoted_models(models) do
    models
    |> Enum.map(&"'#{&1}'")
    |> Enum.join(", ")
  end
end
