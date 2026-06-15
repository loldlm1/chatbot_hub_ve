defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddCompactionWorkflowStage do
  use Ecto.Migration

  def up do
    drop constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check)

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check,
             check: "stage IN ('compaction', 'planner', 'tool', 'answer')"
           )
  end

  def down do
    drop constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check)

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check,
             check: "stage IN ('planner', 'tool', 'answer')"
           )
  end
end
