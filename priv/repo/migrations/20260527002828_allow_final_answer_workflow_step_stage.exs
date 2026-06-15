defmodule AgenticAssistantPlatformVe.Repo.Migrations.AllowFinalAnswerWorkflowStepStage do
  use Ecto.Migration

  def up do
    drop constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check)

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check,
             check: "stage IN ('compaction', 'planner', 'tool', 'answer', 'final_answer')"
           )
  end

  def down do
    drop constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check)

    execute("UPDATE chat_turn_workflow_steps SET stage = 'answer' WHERE stage = 'final_answer'")

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check,
             check: "stage IN ('compaction', 'planner', 'tool', 'answer')"
           )
  end
end
