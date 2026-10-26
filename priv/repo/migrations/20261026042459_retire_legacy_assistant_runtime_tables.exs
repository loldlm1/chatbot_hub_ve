defmodule AgenticAssistantPlatformVe.Repo.Migrations.RetireLegacyAssistantRuntimeTables do
  use Ecto.Migration

  # Accepted empty-start conversion only. Preserve the matched pre-sprint DB;
  # deleting the old control plane is deliberately irreversible.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")

    execute("""
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM chat_sessions WHERE tenant_id IS NULL OR organization_id IS NOT NULL OR scope_type <> 'tenant') OR
          EXISTS (SELECT 1 FROM chat_messages WHERE tenant_id IS NULL OR organization_id IS NOT NULL OR scope_type <> 'tenant') OR
          EXISTS (SELECT 1 FROM chat_turns WHERE tenant_id IS NULL OR organization_id IS NOT NULL OR scope_type <> 'tenant') OR
          EXISTS (SELECT 1 FROM rag_retrieval_traces WHERE tenant_id IS NULL OR organization_id IS NOT NULL OR scope_type <> 'tenant') THEN
        RAISE EXCEPTION 'Backend conversion requires tenant-only rows in an owned fresh target';
      END IF;
    END $$
    """)

    execute("""
    ALTER TABLE chat_sessions
      DROP CONSTRAINT chat_sessions_owner_check,
      DROP CONSTRAINT chat_sessions_scope_type_check,
      DROP COLUMN assistant_id,
      DROP COLUMN organization_id,
      DROP COLUMN scope_type,
      ALTER COLUMN tenant_id SET NOT NULL
    """)

    execute("""
    ALTER TABLE chat_messages
      DROP CONSTRAINT chat_messages_owner_check,
      DROP CONSTRAINT chat_messages_scope_type_check,
      DROP COLUMN assistant_id,
      DROP COLUMN organization_id,
      DROP COLUMN scope_type,
      ALTER COLUMN tenant_id SET NOT NULL
    """)

    execute("""
    ALTER TABLE chat_turns
      DROP CONSTRAINT chat_turns_owner_check,
      DROP CONSTRAINT chat_turns_scope_type_check,
      DROP COLUMN assistant_id,
      DROP COLUMN organization_id,
      DROP COLUMN scope_type,
      ALTER COLUMN tenant_id SET NOT NULL
    """)

    execute("""
    ALTER TABLE rag_retrieval_traces
      DROP CONSTRAINT rag_retrieval_traces_owner_check,
      DROP CONSTRAINT rag_retrieval_traces_scope_type_check,
      DROP COLUMN assistant_id,
      DROP COLUMN organization_id,
      DROP COLUMN scope_type,
      DROP COLUMN llm_attempt_id,
      ALTER COLUMN tenant_id SET NOT NULL
    """)

    # Break the only cycle before the child-first table removals.
    execute("ALTER TABLE agentic_assistants DROP COLUMN default_knowledge_scope_id")

    drop table(:agentic_workflow_activation_kill_switches)
    drop table(:agentic_workflow_gate_decisions)
    drop table(:agentic_workflow_eval_case_results)
    drop table(:agentic_workflow_eval_runs)
    drop table(:agentic_workflow_assignments)
    drop table(:agentic_workflow_versions)
    drop table(:agentic_workflows)
    drop table(:agent_memory_context_manifests)
    drop table(:agent_memory_session_summaries)
    drop table(:agent_memory_peer_cards)
    drop table(:agent_memory_conclusions)
    drop table(:agent_memory_observations)
    drop table(:agent_memory_events)
    drop table(:agent_memory_reasoning_attempts)
    drop table(:agent_memory_sessions)
    drop table(:agent_memory_peers)
    drop table(:chat_turn_workflow_state_snapshots)
    drop table(:chat_turn_workflow_steps)
    drop table(:llm_attempt_context_manifests)
    drop table(:llm_attempt_io_audits)
    drop table(:llm_provider_path_events)
    drop table(:llm_structured_output_audits)
    drop table(:llm_tool_loop_audits)
    drop table(:llm_attempts)
    drop table(:open_router_model_validation_runs)
    drop table(:open_router_provider_endpoints)
    drop table(:open_router_models)
    drop table(:organization_widget_keys)
    drop table(:organization_widget_settings)
    drop table(:widget_settings)
    drop table(:knowledge_scope_tenants)
    drop table(:knowledge_scopes)
    drop table(:assistant_expertise_profiles)
    drop table(:agentic_assistants)
    drop table(:organization_origins)
    drop table(:organization_tenants)
    drop table(:usage_pricing_scenarios)
  end

  def down do
    raise Ecto.MigrationError,
      message:
        "Legacy runtime retirement is irreversible; restore the matched pre-sprint database and source."
  end
end
