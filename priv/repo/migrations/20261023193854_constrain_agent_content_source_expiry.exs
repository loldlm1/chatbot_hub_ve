defmodule AgenticAssistantPlatformVe.Repo.Migrations.ConstrainAgentContentSourceExpiry do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE agent_memory_events c SET expires_at = LEAST(c.expires_at, c.inserted_at + interval '30 days',
      (SELECT MIN(m.retention_until) FROM chat_messages m WHERE m.tenant_id = c.tenant_id
       AND (m.id = c.source_message_id OR m.id = ANY(c.source_message_ids))))
    """)

    # Historical checkpoints have no complete source manifest. Conservatively bind
    # them to the oldest prior message in their immutable conversation.
    execute("""
    UPDATE agent_runs r SET content_expires_at = LEAST(r.content_expires_at,
      r.inserted_at + interval '30 days',
      (SELECT MIN(m.retention_until) FROM chat_messages m
       WHERE m.chat_session_id = r.chat_session_id AND m.inserted_at <= r.inserted_at),
      (SELECT MIN(m.content_expires_at) FROM agent_admin_messages m
       WHERE m.conversation_id = r.admin_conversation_id AND m.inserted_at <= r.inserted_at),
      (SELECT MIN(e.expires_at) FROM agent_memory_cycles c JOIN agent_memory_events e
       ON e.id = ANY(c.source_event_ids) AND e.tenant_id = c.tenant_id WHERE c.run_id = r.id))
    """)

    execute("""
    UPDATE agent_runs child SET content_expires_at = LEAST(child.content_expires_at, root.content_expires_at)
    FROM agent_runs root WHERE child.root_id = root.id
    """)

    for {table, field} <- [
          {"agent_trace_contents", "expires_at"},
          {"agent_admin_messages", "content_expires_at"},
          {"agent_tool_approvals", "content_expires_at"},
          {"agent_catalog_evidence", "expires_at"}
        ] do
      execute(
        "UPDATE #{table} c SET #{field} = LEAST(c.#{field}, r.content_expires_at) FROM agent_runs r WHERE c.run_id = r.id"
      )
    end

    for table <- ["agent_memory_reasoning_attempts", "agent_memory_session_summaries"] do
      execute("""
      UPDATE #{table} c SET expires_at = LEAST(c.expires_at, c.inserted_at + interval '30 days',
        (SELECT MIN(m.retention_until) FROM chat_messages m WHERE m.tenant_id = c.tenant_id AND m.id = ANY(c.source_message_ids)),
        (SELECT MIN(e.expires_at) FROM agent_memory_events e WHERE e.tenant_id = c.tenant_id AND e.id = ANY(c.source_event_ids)))
      """)
    end

    execute("""
    UPDATE agent_memory_reasoning_attempts c SET expires_at = LEAST(c.expires_at, r.content_expires_at)
    FROM agent_runs r WHERE c.agent_run_id = r.id
    """)

    for table <- ["agent_memory_session_summaries", "agent_memory_context_manifests"] do
      execute("""
      UPDATE #{table} c SET expires_at = LEAST(c.expires_at, c.inserted_at + interval '30 days',
        (SELECT a.expires_at FROM agent_memory_reasoning_attempts a WHERE a.id = c.reasoning_attempt_id AND a.tenant_id = c.tenant_id),
        (SELECT MIN(m.retention_until) FROM chat_messages m WHERE m.chat_session_id = c.chat_session_id AND m.inserted_at <= c.inserted_at))
      """)
    end
  end

  # Retention deadlines are monotonic; rollback cannot renew expired content.
  def down, do: :ok
end
