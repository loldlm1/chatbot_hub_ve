defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPhase38NativeToolRoundsToWidgetSettings do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :max_native_tool_rounds, :integer, null: false, default: 3
    end

    create constraint(:widget_settings, :widget_settings_max_native_tool_rounds_check,
             check: "max_native_tool_rounds >= 0 AND max_native_tool_rounds <= 3"
           )
  end
end
