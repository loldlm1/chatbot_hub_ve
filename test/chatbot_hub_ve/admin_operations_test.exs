defmodule ChatbotHubVe.AdminOperationsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.AdminOperations.LLMAttemptAudit
  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.LLM.AttemptIOAudits
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.RAG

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
             ChatbotHubVe.Chat.start_session(scope, origin: "https://store.example.com")

    assert {:ok, _message} =
             ChatbotHubVe.Chat.append_user_message(scope, session, "customer private text")

    summary = AdminOperations.tenant_summary(ChatbotHubVe.Tenants.get_tenant!(scope.tenant_id))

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
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "private workflow question",
               client_turn_id: "widget_turn_workflow_123"
             )

    assert {:ok, _turn} = Chat.run_widget_turn(scope, turn)

    summary = AdminOperations.activity_summary(scope)

    assert Enum.map(summary.recent_workflow_steps, & &1.stage) == ["answer", "planner"]
    assert Enum.all?(summary.recent_workflow_steps, &(&1.workflow_contract == "planned_answer"))
    assert hd(summary.recent_workflow_steps).final_effort == "planner_only"

    refute inspect(summary.recent_workflow_steps) =~ "private workflow question"
  end

  test "turn audit exposes linked redacted context, workflow steps, attempts, and usage" do
    scope = scope_fixture()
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
             &(&1.metadata["workflow_contract"] == "planned_answer")
           )

    assert [%{provider: "fake", model: "fake:test", workflow_phase: "planner"}] = audit.attempts
    refute inspect(audit) =~ "ana@example.com"
  end

  test "chat session audit groups transcript, turns, attempts, memory, and analytics by chat id" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com y tengo una pocesa negra",
               client_turn_id: "widget_session_audit_123"
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)

    assert {:ok, _summary} =
             Chat.compact_session(scope, session,
               reason: "manual",
               mode: :local,
               prompt_budget_mode: "8k",
               preserve_latest_messages: 0
             )

    assert {:ok, audit} = AdminOperations.chat_session_audit(scope, session.public_id)

    assert audit.session.id == session.public_id
    assert audit.analytics.total_turns == 1
    assert audit.analytics.total_messages == 2
    assert audit.analytics.provider_requests == 1
    assert audit.context_budget.sources["recent_transcript"] == 0
    assert audit.compaction_audit.retained_message_count == 2
    assert audit.compaction_audit.active_message_count == 0

    assert audit.compaction_audit.retained_transcript_tokens >=
             audit.compaction_audit.active_transcript_tokens

    assert audit.compaction_audit.decision == :not_needed
    assert audit.context_budget.budget_mode == "8k"
    assert audit.context_budget.session_compaction_min_tokens == 8192
    assert audit.context_budget.sources["summary"] > 0
    assert [%{status: "current", metadata: %{"prompt_budget_mode" => "8k"}}] = audit.summaries
    assert audit.current_summary.metadata["prompt_budget_mode"] == "8k"
    assert [%{id: turn_id}] = audit.turns
    assert turn_id == completed_turn.public_id

    assert [%{role: "user", content_redacted: redacted_user}, %{role: "assistant"}] =
             audit.transcript

    assert redacted_user =~ "[EMAIL]"
    refute inspect(audit) =~ "ana@example.com"

    public_id = session.public_id
    assert audit.memory.normalized_intent =~ "pocesa negra"
    assert audit.memory.active_intent =~ "pocesa negra"

    assert [%{session: %{id: ^public_id}, analytics: %{total_turns: 1}}] =
             AdminOperations.recent_chat_sessions(scope)
  end

  test "chat session audit estimates the full active transcript before compaction" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    Enum.each(1..7, fn index ->
      assert {:ok, _message} = Chat.append_user_message(scope, session, "Pregunta #{index}")
      assert {:ok, _message} = Chat.append_assistant_message(scope, session, "Respuesta #{index}")
    end)

    messages = Chat.list_recent_messages(scope, session)

    assert {:ok, audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert audit.compaction_audit.retained_message_count == 14
    assert audit.compaction_audit.active_message_count == 14

    assert audit.compaction_audit.active_transcript_tokens ==
             CompactionPolicy.token_count(messages)
  end

  test "turn audit exposes exact safe prompt manifests captured per attempt" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito un martillo",
               client_turn_id: "widget_turn_manifest_123"
             )

    assert {:ok, completed_turn} = Chat.run_widget_turn(scope, turn)
    assert {:ok, audit} = AdminOperations.turn_audit(scope, completed_turn.public_id)

    assert manifest = Enum.find(audit.context_manifests, &(&1.workflow_phase == "answer"))
    assert manifest.input_token_estimate > 0
    assert [%{"name" => "final_answer_contract"} | _layers] = manifest.layers
    assert manifest.metadata["prompt_kind"] == "final_answer"
  end

  test "chat and turn audits expose Hub runtime failures separately from provider attempts" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito un taladro",
               client_turn_id: "widget_turn_runtime_123"
             )

    now = DateTime.utc_now(:second)

    from(job in Oban.Job,
      where:
        fragment("?->>?", job.args, ^"chat_turn_id") == ^Integer.to_string(turn.id) and
          job.worker == ^"ChatbotHubVe.Chat.Workers.TurnWorker"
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

    assert [%{origin: "hub_runtime_job", state: "discarded"} = runtime] =
             turn_audit.runtime_diagnostics

    assert runtime.latest_error =~ "character varying(255)"
    assert turn_audit.attempts == []

    assert {:ok, session_audit} = AdminOperations.chat_session_audit(scope, session.public_id)
    assert [%{origin: "hub_runtime_job"}] = session_audit.runtime_diagnostics
    assert session_audit.failure_summary == %{}
    assert session_audit.runtime_failure_summary == %{"hub_runtime_job" => 1}
  end

  test "LLM attempt audit is tenant scoped and returns attempt I/O artifacts" do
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
        metadata: %{"workflow_phase" => "planner", "route_id" => "openrouter/test"}
      })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_request(scope, attempt, %{
               "models" => ["openai/gpt-oss-120b"],
               "messages" => [%{"role" => "user", "content" => "Hola"}]
             })

    assert {:ok, audit} = LLMAttemptAudit.get(scope, attempt.id)
    assert audit.attempt.id == attempt.id
    assert audit.session.id == session.public_id
    assert audit.io_audit.request_json_redacted["models"] == ["openai/gpt-oss-120b"]

    assert {:error, :not_found} = LLMAttemptAudit.get(other_scope, attempt.id)
  end
end
