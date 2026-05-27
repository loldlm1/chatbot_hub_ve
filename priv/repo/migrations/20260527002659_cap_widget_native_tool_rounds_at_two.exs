defmodule ChatbotHubVe.Repo.Migrations.CapWidgetNativeToolRoundsAtTwo do
  use Ecto.Migration

  def up do
    execute(
      "UPDATE widget_settings SET max_native_tool_rounds = 2 WHERE max_native_tool_rounds > 2"
    )

    alter table(:widget_settings) do
      modify :max_native_tool_rounds, :integer, null: false, default: 2
    end

    drop constraint(:widget_settings, :widget_settings_max_native_tool_rounds_check)

    create constraint(:widget_settings, :widget_settings_max_native_tool_rounds_check,
             check: "max_native_tool_rounds >= 0 AND max_native_tool_rounds <= 2"
           )
  end

  def down do
    alter table(:widget_settings) do
      modify :max_native_tool_rounds, :integer, null: false, default: 3
    end

    drop constraint(:widget_settings, :widget_settings_max_native_tool_rounds_check)

    create constraint(:widget_settings, :widget_settings_max_native_tool_rounds_check,
             check: "max_native_tool_rounds >= 0 AND max_native_tool_rounds <= 3"
           )
  end
end
