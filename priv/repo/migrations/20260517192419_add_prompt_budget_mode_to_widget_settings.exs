defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPromptBudgetModeToWidgetSettings do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :prompt_budget_mode, :string
    end

    create constraint(:widget_settings, :widget_settings_prompt_budget_mode_check,
             check: "prompt_budget_mode IS NULL OR prompt_budget_mode IN ('8k', '16k', '32k')"
           )
  end
end
