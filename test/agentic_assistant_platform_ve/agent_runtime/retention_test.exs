defmodule AgenticAssistantPlatformVe.AgentRuntime.RetentionTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CheckpointStore,
    ContentLifetime,
    MemoryFixtures,
    Retention,
    Run
  }

  setup do
    MemoryFixtures.enable()
    tenant = scope_fixture()
    session = chat_session_fixture(tenant)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, tenant.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    {:ok, lease} = Admission.claim({:tenant, tenant.tenant_id}, run.id)

    %{
      tenant: tenant,
      session: session,
      run: run,
      lease: lease,
      saver: CheckpointStore.new(lease),
      config: %{"configurable" => %{"thread_id" => run.id}}
    }
  end

  test "copies inherit oldest source expiry and expired checkpoints cannot be read or recreated",
       f do
    expiry = DateTime.add(DateTime.utc_now(), 60)
    assert {:ok, bound} = ContentLifetime.bind(f.lease, [expiry])
    assert bound.content_expires_at == expiry
    assert {:ok, later} = ContentLifetime.bind(f.lease, [DateTime.add(expiry, 86_400)])
    assert later.content_expires_at == expiry

    checkpoint = %{
      "v" => 1,
      "versions_seen" => %{},
      "id" => "retention",
      "channel_values" => %{"messages" => ["private-copy"]},
      "channel_versions" => %{}
    }

    assert {:ok, config} = CheckpointStore.put(f.saver, f.config, checkpoint, %{}, %{})

    assert :ok =
             CheckpointStore.put_writes(
               f.saver,
               config,
               [{"scratch", "pending-copy"}],
               "task",
               ""
             )

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [content_expires_at: DateTime.add(DateTime.utc_now(), -1)]
    )

    assert {:error, :content_expired} = CheckpointStore.fetch_tuple(f.saver, config)
    assert {:error, :content_expired} = CheckpointStore.put(f.saver, config, checkpoint, %{}, %{})

    assert {:error, :content_expired} =
             CheckpointStore.put_writes(f.saver, config, [{"scratch", "recreated"}], "task2", "")
  end

  test "pruning fences expired execution, removes both checkpoint copies and preserves identity",
       f do
    checkpoint = %{
      "v" => 1,
      "versions_seen" => %{},
      "id" => "retention",
      "channel_values" => %{"body" => "old-copy"},
      "channel_versions" => %{}
    }

    {:ok, config} = CheckpointStore.put(f.saver, f.config, checkpoint, %{}, %{})
    :ok = CheckpointStore.put_writes(f.saver, config, [{"body", "pending-copy"}], "task", "")
    cutoff = DateTime.utc_now()

    assert {:ok, %{checkpoints: 0, pending_writes: 0}} =
             Retention.prune(now: cutoff, tenant_id: f.tenant.tenant_id)

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [content_expires_at: DateTime.add(cutoff, -1)]
    )

    assert {:ok, %{checkpoints: 1, pending_writes: 1}} =
             Retention.prune(now: cutoff, tenant_id: f.tenant.tenant_id)

    retained = Repo.get!(Run, f.run.id)
    assert retained.status == "expired"
    assert retained.fence > f.lease.fence

    assert {:ok, %{checkpoints: 0, pending_writes: 0}} =
             Retention.prune(now: cutoff, tenant_id: f.tenant.tenant_id)
  end

  test "new execution copies old history without renewing its raw-content deadline", f do
    old = chat_message_fixture(f.tenant, f.session, "source from yesterday")
    expiry = DateTime.add(DateTime.utc_now(:second), 60)

    Repo.update_all(from(m in AgenticAssistantPlatformVe.Chat.Message, where: m.id == ^old.id),
      set: [retention_until: expiry]
    )

    latest = chat_message_fixture(f.tenant, f.session, "current request")

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt.messages(
               %{scope: f.tenant, session: f.session},
               %{user_message: latest},
               f.lease
             )

    assert DateTime.compare(Repo.get!(Run, f.run.id).content_expires_at, expiry) == :eq
  end

  test "bounded pruning makes progress past expired audit-only roots", f do
    cutoff = DateTime.utc_now()

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [content_expires_at: DateTime.add(cutoff, -10), status: "completed"]
    )

    session = chat_session_fixture(f.tenant)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, f.tenant.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    {:ok, lease} = Admission.claim({:tenant, f.tenant.tenant_id}, run.id)
    saver = CheckpointStore.new(lease)

    checkpoint = %{
      "v" => 1,
      "versions_seen" => %{},
      "id" => "old-copy",
      "channel_values" => %{},
      "channel_versions" => %{}
    }

    {:ok, _} =
      CheckpointStore.put(
        saver,
        %{"configurable" => %{"thread_id" => run.id}},
        checkpoint,
        %{},
        %{}
      )

    Repo.update_all(from(r in Run, where: r.id == ^run.id),
      set: [content_expires_at: DateTime.add(cutoff, -1)]
    )

    assert {:ok, %{checkpoints: 1}} =
             Retention.prune(now: cutoff, tenant_id: f.tenant.tenant_id, limit: 1)
  end

  test "summary copies inherit source expiry and expired bodies are unreadable before cleanup",
       f do
    alias AgenticAssistantPlatformVe.AgentMemory
    alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary
    message = chat_message_fixture(f.tenant, f.session, "old source")
    deadline = DateTime.add(DateTime.utc_now(:second), 60)

    Repo.update_all(
      from(m in AgenticAssistantPlatformVe.Chat.Message, where: m.id == ^message.id),
      set: [retention_until: deadline]
    )

    {:ok, memory} = AgentMemory.upsert_session(f.tenant, f.session)

    {:ok, summary} =
      AgentMemory.create_session_summary(f.tenant, memory, %{
        summary_type: "short",
        content_redacted: "old source summary",
        source_message_ids: [message.id],
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        retention_policy: "rolling_30d"
      })

    assert summary.expires_at == deadline

    Repo.update_all(from(s in SessionSummary, where: s.id == ^summary.id),
      set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert [] == AgentMemory.list_session_summaries(f.tenant, memory)
  end

  test "expired turn input stays inaccessible and cannot be retried", f do
    alias AgenticAssistantPlatformVe.Chat

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(f.tenant, f.session.public_id, "request",
        client_turn_id: "retention-turn",
        enqueue?: false
      )

    Repo.update_all(from(t in Chat.Turn, where: t.id == ^turn.id), set: [status: "failed"])

    Repo.update_all(from(m in Chat.Message, where: m.id == ^turn.user_message_id),
      set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert %{user_message: nil} = Chat.get_turn(f.tenant, turn.id)

    assert {:error, :turn_not_retryable} =
             Chat.TurnLifecycle.requeue_failed(f.tenant, Repo.reload!(turn))
  end

  test "retrieval evidence cannot outlive the message it copies", f do
    alias AgenticAssistantPlatformVe.{Chat, RAG}
    message = chat_message_fixture(f.tenant, f.session, "old query")

    assert {:ok, _, _} =
             RAG.build_grounding(f.tenant, f.session, message,
               use_chunks: false,
               use_embeddings: false
             )

    assert [_] = RAG.Traces.list_for_session(f.tenant, f.session)

    Repo.update_all(from(m in Chat.Message, where: m.id == ^message.id),
      set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert [] == RAG.Traces.list_for_session(f.tenant, f.session)
    other = chat_message_fixture(f.tenant, f.session, "unassociated old query")

    {:ok, _, orphan} =
      RAG.build_grounding(f.tenant, f.session, other, use_chunks: false, use_embeddings: false)

    Repo.update_all(from(t in RAG.RetrievalTrace, where: t.id == ^orphan.id),
      set: [user_message_id: nil, inserted_at: DateTime.add(DateTime.utc_now(:second), -31, :day)]
    )

    assert {:ok, 2} =
             RAG.Traces.prune_before(DateTime.add(DateTime.utc_now(:second), -30, :day),
               tenant_id: f.tenant.tenant_id
             )
  end

  test "inactive owners do not block retention cleanup", f do
    checkpoint = %{
      "v" => 1,
      "versions_seen" => %{},
      "id" => "inactive",
      "channel_values" => %{},
      "channel_versions" => %{}
    }

    {:ok, _} = CheckpointStore.put(f.saver, f.config, checkpoint, %{}, %{})
    now = DateTime.utc_now()

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [content_expires_at: DateTime.add(now, -1)]
    )

    Repo.update_all(
      from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^f.tenant.tenant_id),
      set: [status: "disabled"]
    )

    assert {:ok, %{checkpoints: 1}} = Retention.prune(now: now, tenant_id: f.tenant.tenant_id)
  end

  test "body expiry keeps native unknown-effect ownership and accepted safe memory", f do
    alias AgenticAssistantPlatformVe.AgentRuntime.{AdminFixtures, Traces}
    alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approval, Effect, Message}
    alias AgenticAssistantPlatformVe.AgentMemory
    admin = AdminFixtures.enqueue({:tenant, f.tenant.tenant_id})
    {:ok, lease} = Admission.claim({:tenant, f.tenant.tenant_id}, admin.run.id)

    {:ok, event} =
      Traces.record(lease, "tool", %{name: "update_resource", phase: "started"}, %{
        "body" => "old tool copy"
      })

    now = DateTime.utc_now()

    approval =
      Repo.insert!(%Approval{
        run_id: admin.run.id,
        session_id: admin.session.id,
        operation_id: Ecto.UUID.generate(),
        interrupt_id: "retention",
        tool_call_id: "call",
        manifest_digest: "manifest",
        authority_digest: "authority",
        action_digest: "action",
        decision_digest: :crypto.strong_rand_bytes(32),
        status: "consumed",
        encrypted_payload: "private preview",
        encrypted_native_nonce: "private nonce",
        expires_at: DateTime.add(now, 900),
        content_expires_at: DateTime.add(now, 30, :day)
      })

    effect =
      Repo.insert!(%Effect{
        root_id: admin.run.id,
        run_id: admin.run.id,
        approval_id: approval.id,
        operation_id: approval.operation_id,
        action_digest: approval.action_digest
      })

    message =
      Repo.insert!(%Message{
        conversation_id: admin.conversation.id,
        run_id: admin.run.id,
        role: "assistant",
        encrypted_content: "private answer",
        content_expires_at: DateTime.add(now, 30, :day)
      })

    {:ok, memory} = AgentMemory.upsert_session(f.tenant, f.session)
    source = chat_message_fixture(f.tenant, f.session, "safe preference source")

    {:ok, accepted} =
      AgentMemory.create_observation(f.tenant, memory, %{
        level: "explicit",
        status: "accepted",
        content: "Prefiere entrega por la tarde",
        source_message_ids: [source.id],
        retention_policy: "durable_memory"
      })

    foreign = AdminFixtures.enqueue({:tenant, scope_fixture().tenant_id})

    Repo.update_all(from(r in Run, where: r.id in ^[admin.run.id, foreign.run.id]),
      set: [content_expires_at: DateTime.add(now, -1)]
    )

    assert {:ok, %{trace_contents: 1, approval_bodies: 1, admin_messages: 1}} =
             Retention.prune(now: now, tenant_id: f.tenant.tenant_id)

    assert Repo.get!(Run, admin.run.id).status == "blocked_unknown"
    assert Repo.get!(Run, foreign.run.id).status == "queued"
    assert Repo.get!(Approval, approval.id).encrypted_payload == nil
    assert Repo.get!(Approval, approval.id).encrypted_native_nonce == nil
    assert Repo.get!(Message, message.id).encrypted_content == nil
    assert Repo.get!(Effect, effect.id).operation_id == effect.operation_id

    refute Repo.exists?(
             from(c in AgenticAssistantPlatformVe.AgentRuntime.TraceContent,
               where: c.event_id == ^event.id
             )
           )

    assert Repo.get!(AgentMemory.Observation, accepted.id).expires_at == nil

    assert {:error, :conversation_busy} =
             AgentRuntime.enqueue({:tenant, f.tenant.tenant_id}, %{
               profile: "admin",
               admin_conversation_id: admin.conversation.id,
               authorization: %AgentRuntime.Admin.Authorization.Authority{
                 session_id: admin.session.id,
                 tenant_id: f.tenant.tenant_id
               }
             })
  end

  test "assembled summary snapshot binds its actual source deadline despite concurrent insertion",
       f do
    alias AgenticAssistantPlatformVe.AgentMemory

    source =
      chat_message_fixture(
        f.tenant,
        f.session,
        "Lista anterior: opcion A economica y opcion B premium"
      )

    expiry = DateTime.add(DateTime.utc_now(:second), 60)

    Repo.update_all(from(m in AgenticAssistantPlatformVe.Chat.Message, where: m.id == ^source.id),
      set: [retention_until: expiry]
    )

    for _ <- 1..13, do: chat_message_fixture(f.tenant, f.session, "contexto reciente")
    latest = chat_message_fixture(f.tenant, f.session, "Cual de esas es mas barata?")
    {:ok, memory} = AgentMemory.upsert_session(f.tenant, f.session)
    handler = "summary-copy-race-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:agentic_assistant_platform_ve, :repo, :query],
        fn _, _, metadata, _ ->
          if Process.get(:insert_trace_summary) == true and
               metadata[:source] == "agent_memory_session_summaries" do
            Process.delete(:insert_trace_summary)

            {:ok, _} =
              AgentMemory.create_session_summary(f.tenant, memory, %{
                summary_type: "short",
                content_redacted: "Lista anterior: opcion A economica y opcion B premium.",
                summary_token_estimate: 18,
                source_start_sequence: source.sequence,
                source_end_sequence: source.sequence,
                source_message_ids: [source.id],
                retention_policy: "rolling_30d"
              })
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    Process.put(:insert_trace_summary, true)

    assert {:ok, messages} =
             AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt.messages(
               %{scope: f.tenant, session: f.session},
               %{user_message: latest},
               f.lease
             )

    refute Process.get(:insert_trace_summary)

    if Enum.any?(
         messages,
         &String.contains?(BeamWeaver.Core.Message.text(&1), "agent_memory_summary")
       ) do
      assert DateTime.compare(Repo.get!(Run, f.run.id).content_expires_at, expiry) == :eq
    end
  end

  test "completed widget replay cannot expose expired messages before pruning", f do
    alias AgenticAssistantPlatformVe.Chat

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(f.tenant, f.session.public_id, "request",
        client_turn_id: "expired-replay",
        enqueue?: false
      )

    {:ok, %{message: assistant}} =
      Chat.append_assistant_message(f.tenant, f.session, "EXPIRED-ANSWER",
        metadata: %{"grounding" => %{"public_cards" => [%{"title" => "EXPIRED-CARD"}]}}
      )

    Repo.update_all(from(t in Chat.Turn, where: t.id == ^turn.id),
      set: [status: "completed", assistant_message_id: assistant.id]
    )

    turn = Repo.reload!(turn) |> Repo.preload([:session, :user_message, :assistant_message])

    Repo.update_all(from(m in Chat.Message, where: m.id in ^[turn.user_message_id, assistant.id]),
      set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert [%Chat.StreamEvent{type: :failed}] = Enum.to_list(Chat.NativeFacade.stream(turn))
  end

  test "delayed completed broadcasts are rechecked against current content lifetime", f do
    alias AgenticAssistantPlatformVe.Chat

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(f.tenant, f.session.public_id, "request",
        client_turn_id: "expired-broadcast",
        enqueue?: false
      )

    {:ok, %{message: assistant}} =
      Chat.append_assistant_message(f.tenant, f.session, "EXPIRED-BROADCAST")

    turn = %{turn | assistant_message: assistant}
    parent = self()

    task =
      Task.async(fn ->
        receive do
          :go -> :ok
        end

        Chat.TurnEvents.stream(turn, fn _ ->
          send(parent, :subscribed)
          []
        end)
        |> Enum.to_list()
      end)

    Ecto.Adapters.SQL.Sandbox.allow(Repo, self(), task.pid)
    send(task.pid, :go)
    assert_receive :subscribed, 1000

    Repo.update_all(from(m in Chat.Message, where: m.id in ^[turn.user_message_id, assistant.id]),
      set: [retention_until: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    Chat.TurnEvents.broadcast(
      turn,
      AgenticAssistantPlatformVe.AgentRuntime.ChatEventAdapter.completed_event(turn)
    )

    assert [%Chat.StreamEvent{type: :failed}] = Task.await(task, 1000)
  end

  test "a selected summary carries its source deadline beyond the recent transcript", f do
    alias AgenticAssistantPlatformVe.AgentMemory
    source = chat_message_fixture(f.tenant, f.session, "opcion A economica")
    expiry = DateTime.add(DateTime.utc_now(:second), 60)

    Repo.update_all(from(m in AgenticAssistantPlatformVe.Chat.Message, where: m.id == ^source.id),
      set: [retention_until: expiry]
    )

    for _ <- 1..13, do: chat_message_fixture(f.tenant, f.session, "contexto reciente")
    latest = chat_message_fixture(f.tenant, f.session, "Cual de esas es mas barata?")
    {:ok, memory} = AgentMemory.upsert_session(f.tenant, f.session)

    {:ok, _} =
      AgentMemory.create_session_summary(f.tenant, memory, %{
        summary_type: "short",
        content_redacted: "Lista anterior: opcion A economica y opcion B premium.",
        summary_token_estimate: 18,
        source_start_sequence: source.sequence,
        source_end_sequence: source.sequence,
        source_message_ids: [source.id],
        retention_policy: "rolling_30d"
      })

    assert {:ok, messages} =
             AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt.messages(
               %{scope: f.tenant, session: f.session},
               %{user_message: latest},
               f.lease
             )

    assert Enum.any?(
             messages,
             &String.contains?(BeamWeaver.Core.Message.text(&1), "agent_memory_summary")
           )

    assert DateTime.compare(Repo.get!(Run, f.run.id).content_expires_at, expiry) == :eq
  end
end
