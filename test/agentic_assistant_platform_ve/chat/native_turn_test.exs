defmodule AgenticAssistantPlatformVe.Chat.NativeTurnTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.{Chat, Providers, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{Message, Session, Turn, TurnLifecycle}
  alias AgenticAssistantPlatformVe.Providers.Cooldown
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  setup do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})
    %{scope: scope, origin: origin, session: session}
  end

  test "input is scoped, redacted and idempotent, with paired reply slots", ctx do
    assert {:ok, first, :created} = submit(ctx, "client_native_first", "Correo qa@example.com")
    assert {:ok, duplicate, :existing} = submit(ctx, "client_native_first", "a different payload")
    assert first.id == duplicate.id
    assert {:ok, second, :created} = submit(ctx, "client_native_second", "Prefiero azul")
    messages = Chat.list_recent_messages(ctx.scope, ctx.session)
    assert Enum.map(messages, & &1.sequence) == [1, 3]
    assert hd(messages).content_redacted == "Correo [EMAIL]"
    assert Repo.aggregate(Turn, :count) == 2
    assert_enqueued(worker: Chat.Workers.TurnWorker, args: %{chat_turn_id: first.id})

    assert {:error, :not_found} =
             Chat.submit_turn(
               scope_fixture(),
               ctx.session.public_id,
               ctx.origin,
               "client_native_foreign",
               "Hola"
             )

    assert {:error, :origin_not_allowed} =
             Chat.submit_turn(
               ctx.scope,
               ctx.session.public_id,
               "https://elsewhere.example",
               "client_native_origin",
               "Hola"
             )

    assert {:error, :turn_pending} = TurnLifecycle.claim(ctx.scope, second.id)
    assert {:ok, claimed, snapshot} = TurnLifecycle.claim(ctx.scope, first.id)
    assert claimed.attempt_generation == 1 and snapshot.version == 1
    assert Enum.map(snapshot.messages, & &1.sequence) == [1]
    assert {:error, :already_running} = TurnLifecycle.claim(ctx.scope, first.id)
  end

  test "only accepted current completion commits a bounded same-session summary", ctx do
    {:ok, first, :created} = submit(ctx, "client_native_summary", "Prefiero azul")
    {:ok, running, snapshot} = TurnLifecycle.claim(ctx.scope, first.id)
    {:ok, second, :created} = submit(ctx, "client_native_queued", "Ahora verde")

    result = %{
      text: "Azul.",
      summary: %{text: "Prefiere azul", covered_sequence: 1, expected_version: snapshot.version},
      citations: []
    }

    assert {:ok, done} = TurnLifecycle.complete(ctx.scope, running, result)
    assert done.status == "completed"
    session = Repo.get!(Session, ctx.session.id)
    assert session.conversation_version == 2
    assert session.summary_redacted == "Prefiere azul"
    assert session.summary_expires_at == session.expires_at
    assert {:ok, next, next_snapshot} = TurnLifecycle.claim(ctx.scope, second.id)
    assert next.attempt_generation == 1 and next_snapshot.version == 2
    assert next_snapshot.summary.tenant_id == ctx.scope.tenant_id
    assert next_snapshot.summary.session_public_id == ctx.session.public_id
    assert Enum.map(next_snapshot.messages, & &1.sequence) == [2, 3]
    assert {:error, :stale_attempt} = TurnLifecycle.complete(ctx.scope, running, result)
    assert Repo.get!(Session, ctx.session.id).summary_redacted == "Prefiere azul"
  end

  test "cancellation and explicit retry fence old results without another input", ctx do
    {:ok, first, :created} = submit(ctx, "client_native_cancel", "Hola")
    {:ok, running, snapshot} = TurnLifecycle.claim(ctx.scope, first.id)

    assert {:ok, cancelled} =
             Chat.cancel_turn(ctx.scope, ctx.session.public_id, ctx.origin, first.public_id)

    assert cancelled.status == "cancelled"

    result = %{
      text: "Respuesta tardía",
      summary: %{text: "No aceptar", covered_sequence: 1, expected_version: snapshot.version},
      citations: []
    }

    assert {:error, :stale_attempt} = TurnLifecycle.complete(ctx.scope, running, result)
    assert Repo.get!(Session, ctx.session.id).summary_redacted == nil

    assert {:ok, retried, :retried} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               first.public_id,
               "retry_native_first"
             )

    assert {:ok, duplicate, :existing} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               first.public_id,
               "retry_native_first"
             )

    assert retried.id == duplicate.id and Repo.aggregate(Message, :count) == 1
    assert {:ok, newer, _} = TurnLifecycle.claim(ctx.scope, retried.id)
    assert newer.attempt_generation == 2
    assert {:error, :stale_attempt} = TurnLifecycle.complete(ctx.scope, running, result)
    assert {:ok, _} = TurnLifecycle.complete(ctx.scope, newer, %{text: "Hola", summary: nil})
  end

  test "deadline, changed version and suspension reject proposed state", ctx do
    {:ok, turn, :created} = submit(ctx, "client_native_fence", "Hola")
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id)
    result = %{text: "Respuesta", summary: nil}

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), -1, :second)]
    )

    assert {:error, :deadline_exceeded} = TurnLifecycle.complete(ctx.scope, running, result)

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), 60, :second)]
    )

    Repo.update_all(from(s in Session, where: s.id == ^ctx.session.id),
      inc: [conversation_version: 1]
    )

    assert {:error, :stale_conversation} = TurnLifecycle.complete(ctx.scope, running, result)

    {:ok, _} =
      Tenants.update_tenant(Tenants.get_tenant!(ctx.scope.tenant_id), %{status: "suspended"})

    assert {:error, :tenant_inactive} = TurnLifecycle.complete(ctx.scope, running, result)
    assert Repo.aggregate(from(m in Message, where: m.role == "assistant"), :count) == 0
  end

  test "an old failed turn cannot reopen after a later turn was accepted", ctx do
    {:ok, first, :created} = submit(ctx, "client_native_old", "Primero")
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, first.id)
    assert {:ok, _} = TurnLifecycle.fail(ctx.scope, running, :provider_unavailable)
    {:ok, _second, :created} = submit(ctx, "client_native_new", "Después")

    assert {:error, :stale_retry} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               first.public_id,
               "retry_native_old"
             )
  end

  test "worker service streams through the native engine even with a cold adapter module", ctx do
    {:ok, _} =
      Providers.connect(
        ctx.scope,
        %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"},
        %{"api_key" => "synthetic-secret"}
      )

    bypass = Bypass.open()
    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    Bypass.expect_once(bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)
      assert body["stream"] == true
      assert body["messages"] |> List.last() |> Map.fetch!("content") == "Hola"
      sse(conn, [frame(%{"content" => "Hola de prueba"}), frame(%{}, "stop")])
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: model.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    {:ok, turn, :created} = submit(ctx, "client_native_engine", "Hola")
    :code.purge(AgenticAssistantPlatformVe.Providers.Model)
    :code.delete(AgenticAssistantPlatformVe.Providers.Model)
    assert :code.is_loaded(AgenticAssistantPlatformVe.Providers.Model) == false

    assert {:ok, done} =
             Chat.run_turn(ctx.scope, turn,
               resolve_connection: resolver,
               cooldown: cooldown,
               use_embeddings: false
             )

    assert done.status == "completed"
    assert Repo.get!(Message, done.assistant_message_id).content_redacted == "Hola de prueba"
    assert Repo.get!(Session, ctx.session.id).conversation_version == 2
    assert {:ok, same} = Chat.run_turn(ctx.scope, done)
    assert same.id == done.id
  end

  defp submit(ctx, client_id, content) do
    Chat.submit_turn(ctx.scope, ctx.session.public_id, ctx.origin, client_id, content)
  end

  test "every prior retry key remains idempotent after newer retries", ctx do
    {:ok, turn, :created} = submit(ctx, "client_retry_history", "Hola")
    {:ok, first, _} = TurnLifecycle.claim(ctx.scope, turn.id)
    {:ok, _} = TurnLifecycle.fail(ctx.scope, first, :provider_unavailable)

    for key <- ["retry_history_A", "retry_history_B"] do
      assert {:ok, _, :retried} =
               Chat.retry_turn(ctx.scope, ctx.session.public_id, ctx.origin, turn.public_id, key)

      assert {:ok, attempt, _} = TurnLifecycle.claim(ctx.scope, turn.id)
      assert {:ok, _} = TurnLifecycle.fail(ctx.scope, attempt, :provider_unavailable)
    end

    before = Repo.aggregate(Oban.Job, :count)

    assert {:ok, same, :existing} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               turn.public_id,
               "retry_history_A"
             )

    assert same.status == "failed" and same.attempt_generation == 3
    assert Repo.aggregate(Oban.Job, :count) == before
    assert Repo.aggregate(Message, :count) == 1
  end

  test "queued cancellation retries without waiting for its obsolete job to drain", ctx do
    {:ok, turn, :created} = submit(ctx, "client_queued_cancel", "Hola")
    {:ok, _} = Chat.cancel_turn(ctx.scope, ctx.session.public_id, ctx.origin, turn.public_id)

    assert {:ok, _, :retried} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               turn.public_id,
               "retry_queued_cancel"
             )

    assert :ok =
             Chat.Workers.TurnWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => ctx.scope.tenant_id,
                 "chat_turn_id" => turn.id,
                 "expected_generation" => 0,
                 "retry_count" => 0
               }
             })

    assert Chat.get_turn(ctx.scope, turn.id).status == "queued"
    assert {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id, 0, 1)
    assert running.attempt_generation == 1
  end

  test "a stale deadline job cannot fail the newly claimed retry", ctx do
    {:ok, turn, :created} = submit(ctx, "client_deadline_generation", "Hola")
    {:ok, first, _} = TurnLifecycle.claim(ctx.scope, turn.id)
    {:ok, _} = TurnLifecycle.fail(ctx.scope, first, :provider_timeout)

    {:ok, _, :retried} =
      Chat.retry_turn(
        ctx.scope,
        ctx.session.public_id,
        ctx.origin,
        turn.public_id,
        "retry_deadline_generation"
      )

    {:ok, newer, _} = TurnLifecycle.claim(ctx.scope, turn.id)

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), -1, :second)]
    )

    assert :ok =
             Chat.Workers.TurnDeadlineWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => ctx.scope.tenant_id,
                 "chat_turn_id" => turn.id,
                 "attempt_generation" => first.attempt_generation
               }
             })

    assert Chat.get_turn(ctx.scope, turn.id).status == "running"

    assert :ok =
             Chat.Workers.TurnDeadlineWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => ctx.scope.tenant_id,
                 "chat_turn_id" => turn.id,
                 "attempt_generation" => newer.attempt_generation
               }
             })

    assert Chat.get_turn(ctx.scope, turn.id).error_type == "deadline_exceeded"
  end

  test "direct internal append cannot consume a turn's reserved reply position", ctx do
    {:ok, turn, :created} = submit(ctx, "client_reserved_reply", "Primero")
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id)
    assert {:ok, %{message: other}} = Chat.append_user_message(ctx.scope, ctx.session, "Después")
    assert other.sequence == 3

    assert {:ok, _} =
             TurnLifecycle.complete(ctx.scope, running, %{text: "Respuesta", summary: nil})

    assert Enum.map(Chat.list_recent_messages(ctx.scope, ctx.session), & &1.sequence) == [1, 2, 3]
  end

  test "invalid proposed summary rolls back the reply and conversation version", ctx do
    {:ok, turn, :created} = submit(ctx, "client_invalid_summary", "Hola")
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id)

    assert {:error, :stale_summary} =
             TurnLifecycle.complete(ctx.scope, running, %{
               text: "Respuesta",
               summary: %{text: "No aceptar", covered_sequence: 1, expected_version: 99}
             })

    assert Repo.get!(Session, ctx.session.id).conversation_version == 1
    assert Repo.aggregate(Message, :count) == 1
    assert Chat.get_turn(ctx.scope, turn.id).status == "running"
  end

  test "durable cancellation after registration prevents even the first native wire", ctx do
    {:ok, _} =
      Providers.connect(
        ctx.scope,
        %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"},
        %{"api_key" => "synthetic-secret"}
      )

    bypass = Bypass.open()

    Bypass.stub(bypass, "POST", "/v1/chat/completions", fn _ ->
      flunk("cancelled Chat attempt dispatched HTTP")
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: model.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    {:ok, turn, :created} = submit(ctx, "client_cancel_before_wire", "Hola")

    assert {:error, :cancelled} =
             Chat.run_turn(ctx.scope, turn,
               resolve_connection: resolver,
               on_guard: fn _ ->
                 # Simulate a cancellation committed by another process/node, bypassing
                 # this node's optional immediate transport notification.
                 Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
                   set: [status: "cancelled", public_status: "cancelled"]
                 )
               end
             )

    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
    assert Repo.aggregate(Message, :count) == 1
  end

  test "cancelled undispatched retries have a bounded lifetime key count", ctx do
    {:ok, turn, :created} = submit(ctx, "client_retry_key_bound", "Hola")
    {:ok, _} = Chat.cancel_turn(ctx.scope, ctx.session.public_id, ctx.origin, turn.public_id)
    Repo.update_all(from(t in Turn, where: t.id == ^turn.id), set: [retry_count: 1000])
    before = Repo.aggregate(Oban.Job, :count)

    assert {:error, :attempt_limit} =
             Chat.retry_turn(
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               turn.public_id,
               "retry_beyond_lifetime"
             )

    assert Repo.aggregate(Oban.Job, :count) == before
    assert Chat.get_turn(ctx.scope, turn.id).attempt_generation == 0
  end

  test "a native product tool records scoped redacted retrieval provenance and one usage event",
       ctx do
    alias AgenticAssistantPlatformVe.{Catalog, RAG.RetrievalTrace, Usage.Event}
    setting = connection_setting_fixture(ctx.scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(
        ctx.scope,
        setting,
        ecommerce_product(external_id: "native-trace-product", name: "Zapatos prueba")
      )

    {:ok, _} =
      Providers.connect(
        ctx.scope,
        %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"},
        %{"api_key" => "synthetic-secret"}
      )

    bypass = Bypass.open()

    Bypass.expect(bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      tools = Jason.decode!(body)["messages"] |> Enum.filter(&(&1["role"] == "tool"))

      if tools == [] do
        call = %{
          "index" => 0,
          "id" => "trace_search",
          "type" => "function",
          "function" => %{
            "name" => "search_products",
            "arguments" => Jason.encode!(%{"query" => "zapatos qa@example.com"})
          }
        }

        sse(conn, [frame(%{"tool_calls" => [call]}), frame(%{}, "tool_calls")])
      else
        sse(conn, [frame(%{"content" => "Encontré zapatos de prueba."}), frame(%{}, "stop")])
      end
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: model.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    {:ok, turn, :created} = submit(ctx, "client_native_retrieval_trace", "Busco zapatos")

    assert {:ok, completed} =
             Chat.run_turn(ctx.scope, turn, resolve_connection: resolver, use_embeddings: false)

    assert completed.status == "completed"

    assert [trace] =
             Repo.all(from(t in RetrievalTrace, where: t.tenant_id == ^ctx.scope.tenant_id))

    assert trace.chat_session_id == ctx.session.id
    assert trace.user_message_id == turn.user_message_id
    assert trace.query_redacted =~ "[EMAIL]"
    refute inspect(trace) =~ "qa@example.com"
    assert [%{"external_id" => "native-trace-product"}] = trace.items
    assert trace.result_count == 1 and product.tenant_id == ctx.scope.tenant_id

    assert Repo.aggregate(
             from(e in Event,
               where:
                 e.tenant_id == ^ctx.scope.tenant_id and
                   e.event_type == "rag.retrieval"
             ),
             :count
           ) == 1
  end

  test "owner intake reloads owner authority and uses the same durable scoped service", ctx do
    owner = operator_fixture()

    assert {:ok, turn, :created} =
             Chat.submit_owner_turn(
               owner,
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               "owner_native_turn",
               "Consulta interna"
             )

    assert turn.tenant_id == ctx.scope.tenant_id
    assert_enqueued(worker: Chat.Workers.TurnWorker, args: %{chat_turn_id: turn.id})
    {:ok, _} = AgenticAssistantPlatformVe.Accounts.disable_user(owner)

    assert {:error, :forbidden} =
             Chat.submit_owner_turn(
               owner,
               ctx.scope,
               ctx.session.public_id,
               ctx.origin,
               "owner_disabled_turn",
               "No aceptar"
             )

    assert Repo.aggregate(Turn, :count) == 1
  end

  test "a truncated provider stream never accepts its partial reply or proposed state", ctx do
    {:ok, seed, :created} = submit(ctx, "client_partial_prior", "Prefiero azul")
    {:ok, seed, _} = TurnLifecycle.claim(ctx.scope, seed.id)

    {:ok, _} =
      TurnLifecycle.complete(ctx.scope, seed, %{
        text: "Preferencia registrada",
        summary: %{text: "Prefiere azul", covered_sequence: 1, expected_version: 1}
      })

    before = Repo.get!(Session, ctx.session.id)

    {:ok, _} =
      Providers.connect(
        ctx.scope,
        %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"},
        %{"api_key" => "synthetic-secret"}
      )

    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      sse(conn, [frame(%{"content" => "Respuesta parcial sin terminar "})], false)
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: model.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    {:ok, turn, :created} = submit(ctx, "client_partial_actual", "Ahora verde")
    assert {:error, _} = Chat.run_turn(ctx.scope, turn, resolve_connection: resolver)
    assert Chat.get_turn(ctx.scope, turn.id).status == "failed"
    after_run = Repo.get!(Session, ctx.session.id)

    assert {after_run.conversation_version, after_run.summary_redacted, after_run.summary_version} ==
             {before.conversation_version, before.summary_redacted, before.summary_version}

    assert Repo.aggregate(from(m in Message, where: m.role == "assistant"), :count) == 1

    refute Enum.any?(
             Chat.list_recent_messages(ctx.scope, ctx.session),
             &String.contains?(&1.content_redacted, "Respuesta parcial")
           )
  end
end
