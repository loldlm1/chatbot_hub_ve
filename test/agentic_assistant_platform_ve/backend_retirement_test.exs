defmodule AgenticAssistantPlatformVe.BackendRetirementTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  test "the converged schema contains one assistant runtime and no retired control-plane tables" do
    %{rows: rows} =
      Ecto.Adapters.SQL.query!(
        Repo,
        "SELECT tablename FROM pg_tables WHERE schemaname = 'public'"
      )

    tables = List.flatten(rows)

    for prefix <-
          ~w(agent_memory agentic_workflow llm_ open_router_ organization_widget knowledge_scope) do
      refute Enum.any?(tables, &String.starts_with?(&1, prefix)), prefix
    end

    for retired <-
          ~w(agentic_assistants assistant_expertise_profiles organization_tenants organization_origins widget_settings usage_pricing_scenarios chat_turn_workflow_steps chat_turn_workflow_state_snapshots) do
      refute retired in tables, retired
    end

    for retained <-
          ~w(tenants organizations tenant_provider_connections tenant_assistant_profiles assistant_runs assistant_run_requests chat_sessions chat_messages chat_turns catalog_products rag_chunks rag_retrieval_traces usage_events usage_daily_rollups) do
      assert retained in tables, retained
    end
  end

  test "conversation and retrieval storage has one mandatory tenant owner" do
    for table <- ~w(chat_sessions chat_messages chat_turns rag_retrieval_traces) do
      %{rows: rows} =
        Ecto.Adapters.SQL.query!(
          Repo,
          "SELECT column_name, is_nullable FROM information_schema.columns WHERE table_schema = 'public' AND table_name = $1",
          [table]
        )

      columns = Map.new(rows, fn [name, nullable] -> {name, nullable} end)
      assert columns["tenant_id"] == "NO", table

      for obsolete <- ~w(scope_type organization_id assistant_id llm_attempt_id) do
        refute Map.has_key?(columns, obsolete), "#{table}.#{obsolete}"
      end
    end
  end
end
