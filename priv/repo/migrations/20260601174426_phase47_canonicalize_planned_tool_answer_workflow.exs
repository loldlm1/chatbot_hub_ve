defmodule AgenticAssistantPlatformVe.Repo.Migrations.Phase47CanonicalizePlannedToolAnswerWorkflow do
  use Ecto.Migration

  def up do
    drop constraint(:widget_settings, :widget_settings_workflow_contract_check)

    execute("""
    UPDATE widget_settings
    SET workflow_contract = 'planned_tool_answer'
    WHERE workflow_contract IS DISTINCT FROM 'planned_tool_answer'
    """)

    execute("""
    ALTER TABLE widget_settings
    ALTER COLUMN workflow_contract SET DEFAULT 'planned_tool_answer'
    """)

    create constraint(
             :widget_settings,
             :widget_settings_workflow_contract_check,
             check: "workflow_contract = 'planned_tool_answer'"
           )
  end

  def down do
    drop constraint(:widget_settings, :widget_settings_workflow_contract_check)

    execute("""
    UPDATE widget_settings
    SET workflow_contract = 'planned_answer'
    WHERE workflow_contract IS DISTINCT FROM 'planned_answer'
    """)

    execute("""
    ALTER TABLE widget_settings
    ALTER COLUMN workflow_contract SET DEFAULT 'planned_answer'
    """)

    create constraint(
             :widget_settings,
             :widget_settings_workflow_contract_check,
             check: "workflow_contract = 'planned_answer'"
           )
  end
end
