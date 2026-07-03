defmodule AgenticAssistantPlatformVe.AdminOperationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.AdminOperations.SanitizedExport
  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.Chat.WorkflowStepStore
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker

  setup :restore_runtime_adoption_config

  test "tenant summaries are scoped and do not return message content" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Scoped Product"),
        enqueue_chunk_index?: false
      )

    {:ok, {:inserted, _other_product}} =
      Catalog.upsert_product(other_scope, other_setting, ecommerce_product(name: "Other Product"),
        enqueue_chunk_index?: false
      )

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    assert {:ok, session} =
             AgenticAssistantPlatformVe.Chat.start_session(scope,
               origin: "https://store.example.com"
             )

    assert {:ok, _message} =
             AgenticAssistantPlatformVe.Chat.append_user_message(
               scope,
               session,
               "customer private text"
             )

    summary =
      AdminOperations.tenant_summary(
        AgenticAssistantPlatformVe.Tenants.get_tenant!(scope.tenant_id)
      )

    assert summary.catalog_products["active"] == 1
    assert summary.rag_chunks["ready"] >= 1
    assert summary.chat_activity.messages == 1
    refute inspect(summary) =~ "customer private text"
  end

  test "job summary does not expose job args" do
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "MISSING_TEST_TOKEN"})

    assert {:ok, _job} = AdminOperations.enqueue_catalog_sync(scope, setting.id)

    assert [%{queue: "catalog", state: "available", count: 1}] = AdminOperations.job_counts()
    assert AdminOperations.recent_failed_jobs() == []
  end

  test "OpenRouter model lifecycle and cleanup write safe audit events" do
    raw_markers = [
      "RAW_PROVIDER_BODY",
      "sk-test-secret",
      "PRIVATE_PROMPT",
      "customer private text"
    ]

    model_id = "example/audit-lifecycle-#{System.unique_integer([:positive])}"
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)
    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)

    {:ok, %{model: failed}} =
      OpenRouterCatalog.mark_validation_failed(validating, %{
        safe_failure_code: "schema_contract",
        safe_failure_message: "RAW_PROVIDER_BODY sk-test-secret",
        step_summaries: %{
          "metadata" => %{
            "status" => "failed",
            "raw_payload" => "RAW_PROVIDER_BODY",
            "private_prompt" => "PRIVATE_PROMPT"
          }
        },
        metadata: %{"customer_message" => "customer private text"}
      })

    assert {:ok, _job} = OpenRouterCatalog.enqueue_validation(failed)
    assert {:ok, %{model: retrying}} = OpenRouterCatalog.retry_validation(failed)

    assert {:ok, %{model: validated}} =
             OpenRouterCatalog.mark_validated(retrying, %{capabilities: strict_capabilities()})

    assert {:ok, _disabled} = OpenRouterCatalog.disable_model(validated)

    [first, second | _rest] = OpenRouterCatalog.validated_models()
    assert {:ok, _reordered} = OpenRouterCatalog.reorder_validated_models([second.id, first.id])

    cleanup_route_id = validated_route!("example/audit-cleanup")
    cleanup_model_id = String.replace_prefix(cleanup_route_id, "openrouter/", "")
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{
               live_llm_routes: [cleanup_route_id, "openrouter/openai/gpt-oss-120b"]
             })

    assert {:ok, _disabled} = OpenRouterCatalog.disable_model(cleanup_model_id)
    assert :ok = perform_job(OpenRouterRouteCleanupWorker, %{"route_id" => cleanup_route_id})

    events = Audit.list_events(limit: 100)
    actions = Enum.map(events, & &1.action)

    for action <- [
          "system.openrouter_model.add",
          "system.openrouter_model.validation_started",
          "system.openrouter_model.validation_failed",
          "system.openrouter_model.validation_retry_enqueued",
          "system.openrouter_model.validation_succeeded",
          "system.openrouter_model.disable",
          "system.openrouter_model.reorder",
          "system.openrouter_route_cleanup"
        ] do
      assert action in actions
    end

    failed_event =
      Enum.find(
        events,
        &(&1.action == "system.openrouter_model.validation_failed" and
            &1.target_id == to_string(failed.id))
      )

    assert failed_event.metadata["model_id"] == failed.model_id
    assert failed_event.metadata["failure_code"] == "schema_contract"
    refute Map.has_key?(failed_event.metadata, "safe_failure_message")
    refute Map.has_key?(failed_event.metadata, "step_summaries")

    retry_event =
      Enum.find(
        events,
        &(&1.action == "system.openrouter_model.validation_retry_enqueued" and
            &1.target_id == to_string(failed.id))
      )

    assert retry_event.metadata["attempt_count"] == 1

    cleanup_event =
      Enum.find(
        events,
        &(&1.action == "system.openrouter_route_cleanup" and &1.tenant_id == scope.tenant_id)
      )

    assert cleanup_event.metadata["removed_route_id"] == cleanup_route_id
    assert cleanup_event.metadata["ordered_route_count"] == 1

    safe_dump = inspect(events)
    Enum.each(raw_markers, &refute(safe_dump =~ &1))
  end

  test "activity summary exposes safe durable turn diagnostics only" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "private customer turn",
               client_turn_id: "widget_turn_admin_123"
             )

    summary = AdminOperations.activity_summary(scope)

    assert summary.turns["queued"] == 1
    assert [%{id: public_id, status: "queued"}] = summary.recent_chat_turns
    assert public_id == turn.public_id
    refute inspect(summary.recent_chat_turns) =~ "private customer turn"
  end

  test "activity summary exposes safe workflow-step diagnostics without transcript content" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "private workflow question",
               client_turn_id: "widget_turn_workflow_123"
             )

    assert {:ok, _turn} = Chat.run_widget_turn(scope, turn)

    summary = AdminOperations.activity_summary(scope)

    assert Enum.map(summary.recent_workflow_steps, & &1.stage) == ["answer", "planner"]

    assert Enum.all?(
             summary.recent_workflow_steps,
             &(&1.workflow_contract == "planned_tool_answer")
           )

    assert hd(summary.recent_workflow_steps).final_effort == "planner_only"

    refute inspect(summary.recent_workflow_steps) =~ "private workflow question"
  end

  test "activity summary exposes AgentMemory status without memory payload content" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, session, "ana@example.com PRIVATE_ACTIVITY_MEMORY")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    {:ok, shopper} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: AgenticAssistantPlatformVe.AgentMemory.Peer.shopper_key(session.public_id),
        peer_type: "shopper",
        display_label: "Shopper"
      })

    {:ok, assistant} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: AgenticAssistantPlatformVe.AgentMemory.Peer.assistant_key(),
        peer_type: "assistant",
        display_label: "Assistant"
      })

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        agent_memory_peer_id: shopper.id,
        source_message_id: message.id,
        event_key: "activity-memory-event:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: "PRIVATE_ACTIVITY_MEMORY [EMAIL]",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
      })

    assert {:ok, _conclusion} =
             AgentMemory.create_conclusion(scope, memory_session, %{
               observer_peer_id: assistant.id,
               observed_peer_id: shopper.id,
               conclusion_type: "current_state",
               status: "accepted",
               content: "PRIVATE_AGENT_MEMORY_CONCLUSION",
               confidence: "high",
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               source_observation_ids: [],
               privacy_class: "derived",
               retention_policy: "durable_memory"
             })

    assert {:ok, _summary} =
             AgentMemory.create_session_summary(scope, memory_session, %{
               summary_type: "current_state",
               status: "current",
               content_redacted: "PRIVATE_AGENT_MEMORY_SUMMARY",
               summary_token_estimate: 12,
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               privacy_class: "derived",
               retention_policy: "rolling_30d"
             })

    assert {:ok, _attempt} =
             AgentMemory.create_reasoning_attempt(scope, memory_session, %{
               attempt_type: "memory_validation",
               status: "succeeded",
               provider: "fake",
               model: "fake:test",
               schema_name: "agent_memory.validation",
               schema_version: 1,
               schema_hash: hash("schema"),
               input_hash: hash("input"),
               output_hash: hash("output"),
               sanitized_output: %{
                 "rejected_candidates" => [%{"content" => "PRIVATE_REJECTED_CANDIDATE"}]
               },
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               input_tokens: 10,
               output_tokens: 3,
               latency_ms: 5,
               retention_policy: "audit_30d",
               expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day),
               metadata: %{"accepted_candidate_count" => 1, "quarantined_candidate_count" => 2}
             })

    assert {:ok, _job} = PruneMemoryWorker.enqueue(%{"tenant_id" => scope.tenant_id})

    other_session = chat_session_fixture(other_scope)
    other_message = chat_message_fixture(other_scope, other_session, "other private memory")
    {:ok, other_memory_session} = AgentMemory.upsert_session(other_scope, other_session)

    {:ok, other_shopper} =
      AgentMemory.upsert_peer(other_scope, %{
        peer_key:
          AgenticAssistantPlatformVe.AgentMemory.Peer.shopper_key(other_session.public_id),
        peer_type: "shopper",
        display_label: "Shopper"
      })

    assert {:ok, _other_event} =
             AgentMemory.append_event(other_scope, other_memory_session, %{
               agent_memory_peer_id: other_shopper.id,
               source_message_id: other_message.id,
               event_key: "other-activity-memory-event:#{other_message.id}",
               event_type: "user_message",
               role: "user",
               content_redacted: "PRIVATE_OTHER_MEMORY",
               source_start_sequence: other_message.sequence,
               source_end_sequence: other_message.sequence,
               source_message_ids: [other_message.id],
               privacy_class: "redacted_message",
               retention_policy: "recent_7d",
               expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
             })

    summary = AdminOperations.activity_summary(scope)

    assert summary.agent_memory.events == 1
    assert summary.agent_memory.conclusions["accepted"] == 1
    assert summary.agent_memory.summaries["current"] == 1
    assert summary.agent_memory.rejected_candidate_count == 2

    assert Enum.any?(summary.agent_memory.queue, fn row ->
             row.worker_name == "PruneMemoryWorker" and row.state == "available"
           end)

    assert [
             %{
               attempt_type: "memory_validation",
               status: "succeeded",
               accepted_count: 1,
               rejected_count: 2
             }
           ] = summary.agent_memory.recent_reasoning_attempts

    safe_dump = inspect(summary.agent_memory)
    refute safe_dump =~ "PRIVATE_ACTIVITY_MEMORY"
    refute safe_dump =~ "PRIVATE_AGENT_MEMORY_CONCLUSION"
    refute safe_dump =~ "PRIVATE_AGENT_MEMORY_SUMMARY"
    refute safe_dump =~ "PRIVATE_REJECTED_CANDIDATE"
    refute safe_dump =~ "PRIVATE_OTHER_MEMORY"
    refute safe_dump =~ "ana@example.com"
  end

  test "turn audit exposes linked redacted context, workflow steps, attempts, and usage" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com y necesito limpiar una pocesa negra",
               client_turn_id: "widget_turn_audit_123"
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)
    assert {:ok, audit} = AdminOperations.turn_audit(scope, completed_turn.public_id)

    assert audit.turn.id == completed_turn.public_id
    assert audit.turn.status == "completed"
    assert audit.assistant_message.role == "assistant"
    assert audit.usage.provider_requests == 1
    assert audit.usage.input_tokens > 0

    assert [%{role: "user", content_redacted: redacted_user}] = audit.context_messages
    assert redacted_user =~ "[EMAIL]"
    refute redacted_user =~ "ana@example.com"

    assert Enum.map(audit.workflow_steps, & &1.stage) == ["planner", "answer"]

    assert Enum.all?(
             audit.workflow_steps,
             &(&1.metadata["workflow_contract"] == "planned_tool_answer")
           )

    assert [%{provider: "fake", model: "fake:test", workflow_phase: "planner"}] = audit.attempts
    refute inspect(audit) =~ "ana@example.com"
  end

  test "chat session audit groups transcript, turns, attempts, memory, and analytics by chat id" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com y tengo una pocesa negra",
               client_turn_id: "widget_session_audit_123"
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)

    messages = Chat.list_recent_messages(scope, session)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    assert {:ok, _summary} =
             AgentMemory.create_session_summary(scope, memory_session, %{
               summary_type: "current_state",
               status: "current",
               content_redacted: "Resumen [EMAIL] de la consulta sobre pocesa negra.",
               summary_token_estimate: 14,
               source_start_sequence: 1,
               source_end_sequence: 2,
               source_message_ids: Enum.map(messages, & &1.id),
               privacy_class: "derived",
               retention_policy: "rolling_30d",
               metadata: %{"schema_name" => "agent_memory_summary", "schema_version" => "v1"}
             })

    assert {:ok, audit} = AdminOperations.chat_session_audit(scope, session.public_id)

    assert audit.session.id == session.public_id
    assert audit.analytics.total_turns == 1
    assert audit.analytics.total_messages == 2
    assert audit.analytics.provider_requests == 1
    assert audit.context_budget.sources["recent_transcript"] > 0
    assert audit.context_budget.sources["agent_memory_summary"] == 14
    assert audit.context_audit.retained_message_count == 2
    assert audit.context_audit.has_current_summary == true
    assert audit.context_audit.prompt_context_policy == "agent_memory_context_assembler_v1"
    assert audit.context_budget.budget_mode == "8k"
    assert [%{status: "current", summary_type: "current_state"}] = audit.summaries
    assert audit.current_summary.summary_type == "current_state"
    assert [%{id: turn_id}] = audit.turns
    assert turn_id == completed_turn.public_id

    assert [%{role: "user", content_redacted: redacted_user}, %{role: "assistant"}] =
             audit.transcript

    assert redacted_user =~ "[EMAIL]"
    refute inspect(audit) =~ "ana@example.com"

    public_id = session.public_id
    assert audit.memory.counts.summaries == 1

    assert [%{session: %{id: ^public_id}, analytics: %{total_turns: 1}}] =
             AdminOperations.recent_chat_sessions(scope)
  end

  test "chat session audit estimates the retained transcript for context assembly" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    Enum.each(1..7, fn index ->
      assert {:ok, _message} = Chat.append_user_message(scope, session, "Pregunta #{index}")
      assert {:ok, _message} = Chat.append_assistant_message(scope, session, "Respuesta #{index}")
    end)

    messages = Chat.list_recent_messages(scope, session)

    assert {:ok, audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert audit.context_audit.retained_message_count == 14

    assert audit.context_audit.retained_transcript_tokens ==
             PromptBudget.messages_tokens(messages)
  end

  test "turn audit exposes exact safe prompt manifests captured per attempt" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito un martillo",
               client_turn_id: "widget_turn_manifest_123"
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)
    assert {:ok, audit} = AdminOperations.turn_audit(scope, completed_turn.public_id)

    assert manifest = Enum.find(audit.context_manifests, &(&1.workflow_phase == "final_answer"))
    assert manifest.input_token_estimate > 0

    assert [
             %{
               "name" => "final_answer_contract",
               "format" => "xml",
               "messages" => [%{"content_sha256" => hash, "tier" => "stable"} | _messages]
             }
             | _layers
           ] = manifest.layers

    assert byte_size(hash) == 64
    assert manifest.metadata["prompt_kind"] == "final_answer"

    safe_dump = inspect(manifest)
    refute safe_dump =~ "Necesito un martillo"
    refute safe_dump =~ "<rol_asistente>"
    refute safe_dump =~ "\"content\""
  end

  test "turn and attempt audits expose compact workflow-state snapshots safely" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Mi correo ana@example.com",
               client_turn_id: "workflow_state_admin_audit_123",
               enqueue?: false
             )

    step = WorkflowStepStore.start(scope, [turn: turn], "tool", %{})

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "workflow-state-admin"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "tool_orchestrator"}
             })

    assert {:ok, _tool_snapshot} =
             WorkflowStateSnapshots.create(scope, turn, %{
               workflow_step: step,
               llm_attempt: attempt,
               phase: "tool_orchestrator",
               phase_index: 2,
               state_version: "workflow_state_v1",
               state_hash: String.duplicate("b", 64),
               snapshot: %{
                 "state_version" => "workflow_state_v1",
                 "workflow_contract" => "planned_tool_answer",
                 "phase_index" => 2,
                 "tool_rounds_used" => 1,
                 "tool_round_limit_reached" => false,
                 "evidence_status" => "insufficient",
                 "last_planner_decision" => %{
                   "turn_action" => "tool_assessment",
                   "normalized_query" => "poceta negra"
                 },
                 "tool_progress" => [
                   %{
                     "round_index" => 1,
                     "evidence_status" => "insufficient",
                     "candidate_count" => 3,
                     "matched_count" => 1,
                     "filtered_count" => 2,
                     "failed_tool_count" => 0,
                     "limitations" => ["no live inventory"],
                     "raw_tool_results" => "private tool payload"
                   }
                 ],
                 "compact_chain" => [
                   %{
                     "phase" => "tool_orchestrator",
                     "phase_index" => 2,
                     "round_index" => 1,
                     "evidence_status" => "insufficient",
                     "candidate_count" => 3
                   }
                 ],
                 "raw_user_text" => "ana@example.com"
               },
               metadata: %{"provider_prompt" => "secret prompt", "token" => "secret-token"}
             })

    assert {:ok, _planner_snapshot} =
             WorkflowStateSnapshots.create(scope, turn, %{
               workflow_step: step,
               llm_attempt: attempt,
               phase: "planner",
               phase_index: 1,
               state_version: "workflow_state_v1",
               state_hash: String.duplicate("a", 64),
               snapshot: %{
                 "state_version" => "workflow_state_v1",
                 "workflow_contract" => "planned_tool_answer",
                 "phase_index" => 1,
                 "last_planner_decision" => %{"turn_action" => "tool_assessment"},
                 "compact_chain" => [
                   %{
                     "phase" => "planner",
                     "phase_index" => 1,
                     "turn_action" => "tool_assessment"
                   }
                 ]
               },
               metadata: %{}
             })

    assert {:ok, audit} = AdminOperations.turn_audit(scope, turn.public_id)
    assert [%{phase: "planner"}, tool_snapshot] = audit.workflow_state_snapshots
    assert tool_snapshot.phase == "tool_orchestrator"
    assert tool_snapshot.state_hash_short == String.duplicate("b", 12)
    assert tool_snapshot.workflow_contract == "planned_tool_answer"
    assert tool_snapshot.action == "tool_assessment"
    assert tool_snapshot.round_index == 1
    assert tool_snapshot.evidence_status == "insufficient"
    assert tool_snapshot.candidate_count == 3
    assert tool_snapshot.matched_count == 1
    assert tool_snapshot.filtered_count == 2
    assert tool_snapshot.failed_tool_count == 0
    assert tool_snapshot.limitations == ["no live inventory"]

    refute inspect(audit.workflow_state_snapshots) =~ "ana@example.com"
    refute inspect(audit.workflow_state_snapshots) =~ "private tool payload"
    refute inspect(audit.workflow_state_snapshots) =~ "secret prompt"
    refute inspect(audit.workflow_state_snapshots) =~ "secret-token"

    assert {:ok, attempt_audit} = LLMAttemptAudit.get(scope, attempt.id)

    assert Enum.map(attempt_audit.workflow_state_snapshots, & &1.phase) == [
             "planner",
             "tool_orchestrator"
           ]

    assert {:ok, session_audit} = AdminOperations.chat_session_audit(scope, session.public_id)

    assert Enum.map(session_audit.workflow_state_snapshots, & &1.phase) == [
             "planner",
             "tool_orchestrator"
           ]

    assert {:error, :not_found} = AdminOperations.turn_audit(other_scope, turn.public_id)
    assert {:error, :not_found} = LLMAttemptAudit.get(other_scope, attempt.id)
  end

  test "chat and turn audits expose Platform runtime failures separately from provider attempts" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito un taladro",
               client_turn_id: "widget_turn_runtime_123"
             )

    now = DateTime.utc_now(:second)

    assert {:ok, started_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "runtime-provider-succeeded"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "planner", "route_id" => "openrouter:preferred"}
             })

    _succeeded_attempt =
      started_attempt
      |> Attempt.update_changeset(%{
        status: "succeeded",
        latency_ms: 100,
        input_tokens: 12,
        output_tokens: 4,
        estimated_cost_micros: 5
      })
      |> Repo.update!()

    _failed_turn =
      turn
      |> Turn.update_changeset(%{
        status: "failed",
        public_status: "failed",
        completed_at: now,
        error_type: "provider_unavailable",
        error_message: "Assistant is unavailable",
        metadata: %{"failure_category" => "runtime_worker_crash"}
      })
      |> Repo.update!()

    from(job in Oban.Job,
      where:
        fragment("?->>?", job.args, ^"chat_turn_id") == ^Integer.to_string(turn.id) and
          job.worker == ^"AgenticAssistantPlatformVe.Chat.Workers.TurnWorker"
    )
    |> Repo.update_all(
      set: [
        state: "discarded",
        attempt: 1,
        attempted_at: now,
        errors: [
          %{
            "at" => DateTime.to_iso8601(now),
            "attempt" => 1,
            "error" =>
              "** (Postgrex.Error) ERROR 22001 value too long for type character varying(255)"
          }
        ]
      ]
    )

    assert {:ok, turn_audit} = AdminOperations.turn_audit(scope, turn.public_id)

    assert [%{origin: "platform_runtime_job", state: "discarded"} = runtime] =
             turn_audit.runtime_diagnostics

    assert runtime.latest_error =~ "character varying(255)"
    assert runtime.diagnosis.category == "runtime_worker_crash"
    assert turn_audit.primary_diagnosis.category == "runtime_worker_crash"
    assert [%{status: "succeeded"}] = turn_audit.attempts

    assert {:ok, turn_workspace} = AdminOperations.turn_workspace(scope, turn.public_id)
    assert turn_workspace.summary.provider_attempt_failures == 0
    assert turn_workspace.summary.runtime_worker_failures == 1
    assert turn_workspace.summary.user_visible_turn_failures == 1
    assert turn_workspace.summary.outcome_reason == "runtime_worker_crash"

    assert {:ok, session_audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert [%{origin: "platform_runtime_job"}] = session_audit.runtime_diagnostics
    assert session_audit.primary_diagnosis.category == "runtime_worker_crash"
    assert session_audit.failure_summary == %{}
    assert session_audit.runtime_failure_summary == %{"platform_runtime_job" => 1}

    assert {:ok, session_workspace} = AdminOperations.session_workspace(scope, session.public_id)
    assert session_workspace.overview.provider_attempt_failures == 0
    assert session_workspace.overview.runtime_worker_failures == 1
    assert session_workspace.overview.user_visible_turn_failures == 1
    assert session_workspace.overview.outcome_reason == "runtime_worker_crash"
  end

  test "turn export recognizes safe stored incident shape with workflow and runtime failures" do
    scope = scope_fixture()
    %{session: session, turn: turn} = stored_safe_incident_fixture(scope)

    assert {:ok, turn_audit} = AdminOperations.turn_audit(scope, turn.public_id)
    assert [%{status: "succeeded"}] = turn_audit.attempts

    runtime_origins = Enum.map(turn_audit.runtime_diagnostics, & &1.origin)
    assert "platform_turn_lifecycle" in runtime_origins
    assert "platform_workflow_step" in runtime_origins
    assert "platform_runtime_job" in runtime_origins

    assert turn_audit.primary_diagnosis.category == "backend_watchdog_timeout"

    assert {:ok, turn_workspace} = AdminOperations.turn_workspace(scope, turn.public_id)
    assert turn_workspace.summary.provider_attempt_failures == 0
    assert turn_workspace.summary.failed_attempts == 0
    assert turn_workspace.summary.workflow_step_failures == 1
    assert turn_workspace.summary.runtime_worker_failures == 1
    assert turn_workspace.summary.backend_watchdog_timeouts == 1
    assert turn_workspace.summary.user_visible_turn_failures == 1
    assert turn_workspace.summary.outcome_reason == "backend_watchdog_timeout"

    assert {:ok, session_workspace} = AdminOperations.session_workspace(scope, session.public_id)
    assert session_workspace.overview.provider_attempt_failures == 0
    assert session_workspace.overview.workflow_step_failures == 1
    assert session_workspace.overview.runtime_worker_failures == 1
    assert session_workspace.overview.backend_watchdog_timeouts == 1

    assert {:ok, export} = SanitizedExport.turn(scope, turn.public_id)
    assert %{"resource" => resource} = Jason.decode!(export.content)

    assert resource["summary"]["provider_attempt_failures"] == 0
    assert resource["summary"]["failed_attempts"] == 0
    assert resource["summary"]["workflow_step_failures"] == 1
    assert resource["summary"]["runtime_worker_failures"] == 1
    assert resource["summary"]["backend_watchdog_timeouts"] == 1
    assert resource["summary"]["outcome_reason"] == "backend_watchdog_timeout"
    assert resource["diagnosis"]["category"] == "backend_watchdog_timeout"

    assert [%{"kind" => "workflow_step", "phase" => "final_answer", "status" => "failed"}] =
             resource["timeline"]

    refute export.content =~ "raw customer"
    refute export.content =~ "deterministic prompt"
    refute export.content =~ "provider body"
    refute export.content =~ "aapv_wgt_"
  end

  test "LLM attempt inspector is tenant scoped and returns safe structural I/O" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{
          "workflow_phase" => "planner",
          "route_id" => "openrouter/test",
          "ordered_route_index" => 2,
          "ordered_route_count" => 3,
          "route_retry_index" => 1,
          "route_retry_budget" => 1,
          "ordered_route_exhausted" => true,
          "ordered_route_fallback_reason" => "missing_message_content",
          "wall_elapsed_ms" => 8_000,
          "provider_elapsed_ms" => 7_800,
          "output_tokens_per_second" => 200.0,
          "provider_output_tokens_per_second" => 205.13,
          "reasoning_enabled" => true,
          "reasoning_effort" => "medium",
          "reasoning_format" => "hidden",
          "reasoning_exclude" => true,
          "reasoning_policy" => "tenant_phase_reasoning"
        }
      })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_request(scope, attempt, %{
               "models" => ["openai/gpt-oss-120b"],
               "messages" => [%{"role" => "user", "content" => "Hola"}]
             })

    assert {:ok, audit} = LLMAttemptAudit.get(scope, attempt.id)
    assert audit.attempt.id == attempt.id
    assert audit.session.id == session.public_id
    assert audit.attempt.ordered_route_index == 2
    assert audit.attempt.ordered_route_count == 3
    assert audit.attempt.route_retry_index == 1
    assert audit.attempt.route_retry_budget == 1
    assert audit.attempt.ordered_route_exhausted == true
    assert audit.attempt.ordered_route_fallback_reason == "missing_message_content"
    assert audit.attempt.wall_elapsed_ms == 8_000
    assert audit.attempt.provider_elapsed_ms == 7_800
    assert audit.attempt.output_tokens_per_second == 200.0
    assert audit.attempt.provider_output_tokens_per_second == 205.13
    assert audit.attempt.reasoning_enabled == true
    assert audit.attempt.reasoning_effort == "medium"
    assert audit.attempt.reasoning_format == "hidden"
    assert audit.attempt.reasoning_exclude == true
    assert audit.attempt.reasoning_policy == "tenant_phase_reasoning"
    assert audit.io_audit.request_json_redacted["models"] == ["openai/gpt-oss-120b"]
    refute Map.has_key?(audit.io_audit.request_json_redacted, "messages")
    assert audit.summary.phase == "planner"
    assert audit.summary.mode == :retry_or_fallback
    assert audit.summary.route.label == "2 of 3"
    assert audit.summary.retry.route_retry_index == 1
    assert audit.summary.retry.route_retry_budget == 1
    assert audit.summary.retry.fallback_reason == "missing_message_content"
    assert audit.summary.timings.wall_elapsed_ms == 8_000
    assert audit.summary.timings.provider_elapsed_ms == 7_800
    assert audit.safe_structural_io.request.label == "Safe request structure"
    assert audit.safe_structural_io.request.available? == true
    assert audit.safe_structural_io.request.raw_provider_body_available? == false
    assert audit.safe_structural_io.response.state == :unavailable
    assert audit.safe_structural_io.raw_provider_body_available? == false
    assert audit.raw_safe_metadata.attempt.reasoning_effort == "medium"
    assert audit.raw_safe_metadata.attempt.reasoning_exclude == true
    assert audit.raw_safe_metadata.attempt.reasoning_policy == "tenant_phase_reasoning"
    assert audit.raw_safe_metadata.raw_provider_body_available? == false
    assert :response_structure in audit.diagnostics.unavailable_fields
    assert :provider_http_status in audit.diagnostics.unavailable_fields

    assert {:error, :not_found} = LLMAttemptAudit.get(other_scope, attempt.id)
  end

  defp validated_route!(model_id) do
    model_id = "#{model_id}-#{System.unique_integer([:positive])}"

    {:ok, model} =
      OpenRouterCatalog.add_model(model_id,
        enqueue_validation?: false,
        capabilities: strict_capabilities()
      )

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)

    OpenRouterModel.route_id(validated)
  end

  defp stored_safe_incident_fixture(scope) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "safe incident widget request",
               client_turn_id: "safe_incident_#{System.unique_integer([:positive])}"
             )

    now = DateTime.utc_now(:second)

    assert {:ok, started_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: hash("safe incident provider request"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "final_answer",
                 "workflow_contract" => "planned_tool_answer",
                 "route_id" => "openrouter:preferred"
               }
             })

    succeeded_attempt =
      started_attempt
      |> Attempt.update_changeset(%{
        status: "succeeded",
        latency_ms: 120,
        input_tokens: 18,
        output_tokens: 6,
        estimated_cost_micros: 7
      })
      |> Repo.update!()

    step =
      WorkflowStepStore.start(scope, [turn: turn], "final_answer", %{
        "workflow_contract" => "planned_tool_answer"
      })

    :ok =
      WorkflowStepStore.fail(
        scope,
        step,
        LLMError.invalid_response("Safe structured response was rejected", %{
          "contract_failure" => "blank_answer_text"
        }),
        succeeded_attempt
      )

    failed_turn =
      turn
      |> Turn.update_changeset(%{
        status: "failed",
        public_status: "failed",
        completed_at: now,
        error_type: "timeout",
        error_message: "Assistant is unavailable",
        metadata: %{
          "failure_category" => "backend_turn_deadline",
          "timeout_layer" => "backend_watchdog"
        }
      })
      |> Repo.update!()

    {updated_jobs, _} =
      from(job in Oban.Job,
        where:
          fragment("?->>?", job.args, ^"tenant_id") == ^Integer.to_string(scope.tenant_id) and
            fragment("?->>?", job.args, ^"chat_turn_id") == ^Integer.to_string(turn.id) and
            job.worker == ^"AgenticAssistantPlatformVe.Chat.Workers.TurnWorker"
      )
      |> Repo.update_all(
        set: [
          state: "discarded",
          attempt: 1,
          attempted_at: now,
          errors: [
            %{
              "at" => DateTime.to_iso8601(now),
              "attempt" => 1,
              "error" =>
                "** (Postgrex.Error) ERROR 22001 value too long for type character varying(255)"
            }
          ]
        ]
      )

    assert updated_jobs == 1

    %{session: session, turn: failed_turn, attempt: succeeded_attempt}
  end

  defp hash(value), do: :crypto.hash(:sha256, value)

  defp strict_capabilities do
    %{
      "reasoning" => true,
      "tools" => true,
      "tool_choice" => true,
      "structured_outputs" => true,
      "response_format" => true
    }
  end
end
