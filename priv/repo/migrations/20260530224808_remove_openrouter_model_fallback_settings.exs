defmodule AgenticAssistantPlatformVe.Repo.Migrations.RemoveOpenrouterModelFallbackSettings do
  use Ecto.Migration

  @legacy_default_openrouter_model_fallbacks [
    "openai/gpt-oss-120b",
    "openai/gpt-oss-20b",
    "google/gemma-4-26b-a4b-it"
  ]

  def up do
    drop constraint(:widget_settings, :widget_settings_openrouter_model_fallbacks_nonempty_check)

    drop constraint(
           :widget_settings,
           :widget_settings_openrouter_fallback_provider_strategy_check
         )

    alter table(:widget_settings) do
      remove :openrouter_model_fallbacks
      remove :openrouter_fallback_provider_strategy
    end
  end

  def down do
    alter table(:widget_settings) do
      add :openrouter_model_fallbacks, {:array, :string},
        null: false,
        default: @legacy_default_openrouter_model_fallbacks

      add :openrouter_fallback_provider_strategy, :string,
        null: false,
        default: "capability_throughput_price"
    end

    create constraint(
             :widget_settings,
             :widget_settings_openrouter_model_fallbacks_nonempty_check,
             check: "coalesce(array_length(openrouter_model_fallbacks, 1), 0) BETWEEN 1 AND 5"
           )

    create constraint(
             :widget_settings,
             :widget_settings_openrouter_fallback_provider_strategy_check,
             check:
               "openrouter_fallback_provider_strategy IN ('capability_only', 'capability_throughput_price')"
           )
  end
end
