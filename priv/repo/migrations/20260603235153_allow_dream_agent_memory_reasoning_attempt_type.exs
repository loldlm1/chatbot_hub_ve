defmodule AgenticAssistantPlatformVe.Repo.Migrations.AllowDreamAgentMemoryReasoningAttemptType do
  use Ecto.Migration

  @old_types "('memory_derivation', 'memory_validation', 'summary', 'context_assembly', 'consolidation')"
  @new_types "('memory_derivation', 'memory_validation', 'summary', 'context_assembly', 'consolidation', 'dream')"

  def up do
    execute("""
    ALTER TABLE agent_memory_reasoning_attempts
    DROP CONSTRAINT am_reasoning_attempts_type_check
    """)

    execute("""
    ALTER TABLE agent_memory_reasoning_attempts
    ADD CONSTRAINT am_reasoning_attempts_type_check
    CHECK (attempt_type IN #{@new_types})
    """)
  end

  def down do
    execute("""
    ALTER TABLE agent_memory_reasoning_attempts
    DROP CONSTRAINT am_reasoning_attempts_type_check
    """)

    execute("""
    ALTER TABLE agent_memory_reasoning_attempts
    ADD CONSTRAINT am_reasoning_attempts_type_check
    CHECK (attempt_type IN #{@old_types})
    """)
  end
end
