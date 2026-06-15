defmodule AgenticAssistantPlatformVe.Repo.Migrations.AllowFinalAnswerStructuredOutputAuditPhase do
  use Ecto.Migration

  def up do
    drop constraint(:llm_structured_output_audits, :llm_structured_output_audits_phase_check)

    create constraint(:llm_structured_output_audits, :llm_structured_output_audits_phase_check,
             check: "workflow_phase IN ('planner', 'answer', 'final_answer', 'compaction')"
           )
  end

  def down do
    drop constraint(:llm_structured_output_audits, :llm_structured_output_audits_phase_check)

    execute(
      "UPDATE llm_structured_output_audits SET workflow_phase = 'answer' WHERE workflow_phase = 'final_answer'"
    )

    create constraint(:llm_structured_output_audits, :llm_structured_output_audits_phase_check,
             check: "workflow_phase IN ('planner', 'answer', 'compaction')"
           )
  end
end
