defmodule AgenticAssistantPlatformVe.Assistant.SummarizationTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  alias AgenticAssistantPlatformVe.Assistant.{
    Audit,
    Context,
    ConversationState,
    ExecutionGuard,
    RunRequest
  }

  alias AgenticAssistantPlatformVe.Providers.{Model, Cooldown}
  alias BeamWeaver.Core.Message

  setup do
    scope = scope_fixture()

    rows =
      for n <- 1..21,
          do: %{
            sequence: n,
            role: if(rem(n, 2) == 1, do: "user", else: "assistant"),
            content_redacted: "Synthetic preference #{n}: " <> String.duplicate("blue ", 90)
          }

    snapshot = %{
      tenant_id: scope.tenant_id,
      session_public_id: "chat_sess_summary",
      turn_public_id: "chat_turn_summary",
      attempt: 1,
      version: 3,
      last_sequence: 21,
      messages: rows
    }

    {:ok, context} = Context.build(scope, snapshot, input_token_budget: 4_096)

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    {:ok, run} = Audit.start(scope, Map.put(context.snapshot, :config_hash, context.config_hash))
    bypass = Bypass.open()
    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    resolver = fn _ ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: :openai,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    {:ok, guard} =
      ExecutionGuard.open(scope, [model],
        audit_run: run,
        resolve_connection: resolver,
        cooldown: cooldown
      )

    on_exit(fn -> ExecutionGuard.close(guard) end)
    %{scope: scope, context: context, model: model, guard: guard, bypass: bypass, run: run}
  end

  test "native summarization selects a prefix, retains the newest input and accounts one bounded call",
       ctx do
    Bypass.expect_once(ctx.bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)
      assert body["max_completion_tokens"] == 512 or body["max_tokens"] == 512
      # Native partitioning selects the complete prefix; a second hidden trim
      # must not silently drop the earliest preference from that prefix.
      assert length(body["messages"]) == 16
      assert Enum.at(body["messages"], 1)["content"] =~ "preference 1:"
      json(conn, completion("Prefiere azul; la corrección más reciente prevalece."))
    end)

    assert {:ok, proposed} = ConversationState.propose(ctx.context, [ctx.model], ctx.guard)
    assert proposed.summary.expected_version == 3
    assert proposed.summary.covered_sequence < 21
    assert proposed.summary.text =~ "Prefiere azul"
    assert Message.text(List.last(proposed.messages)) =~ "preference 21"
    assert length(proposed.messages) < 21
    assert [request] = Repo.all(from r in RunRequest, where: r.run_id == ^ctx.run.id)
    assert request.purpose == "summary" and request.input_tokens == 12
    assert request.status == "completed"
    refute ExecutionGuard.snapshot(ctx.guard).public_text
  end

  test "a failed summary makes one request and proposes no accepted state", ctx do
    Bypass.expect_once(ctx.bypass, fn conn ->
      json(conn, %{"error" => %{"message" => "synthetic-private-error"}}, 503)
    end)

    assert {:error, :provider_unavailable} =
             ConversationState.propose(ctx.context, [ctx.model], ctx.guard)

    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 1
    assert Repo.all(from r in RunRequest, where: r.run_id == ^ctx.run.id) |> length() == 1
  end

  test "many short messages summarize before reaching the snapshot row ceiling", ctx do
    rows =
      for n <- 1..181,
          do: %{
            sequence: n,
            role: if(rem(n, 2) == 1, do: "user", else: "assistant"),
            content_redacted: "Synthetic"
          }

    snapshot = Map.merge(ctx.context.snapshot, %{messages: rows, last_sequence: 181})
    {:ok, context} = Context.build(ctx.scope, snapshot)
    assert Context.estimate_tokens(context.messages) < context.limits.summary_trigger

    Bypass.expect_once(ctx.bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert length(Jason.decode!(body)["messages"]) == 176
      json(conn, completion("Preferencias sintéticas conservadas."))
    end)

    assert {:ok, %{summary: %{covered_sequence: 175}, messages: messages}} =
             ConversationState.propose(context, [ctx.model], ctx.guard)

    assert length(messages) == 7
  end

  test "native retention moves its cutoff to preserve a complete tool pair and newest correction",
       ctx do
    call =
      BeamWeaver.Core.Messages.tool_call(
        id: "call_pair",
        name: "search_products",
        args: %{"query" => "synthetic"}
      )

    ai = Message.assistant("", tool_calls: [call])
    tool = Message.tool("{\"products\":[]}", tool_call_id: "call_pair")
    latest = Message.user("Newest correction: green")

    messages = [
      Message.user("Old preference blue"),
      Message.assistant("Understood"),
      Message.user("Search"),
      ai,
      tool,
      latest
    ]

    context = %{
      ctx.context
      | messages: messages,
        sequences: [1, 2, 3, 4, 5, 6],
        limits: %{ctx.context.limits | summary_trigger: 1, keep_recent: 2}
    }

    Bypass.expect_once(ctx.bypass, fn conn ->
      json(conn, completion("Preferencia anterior azul; las correcciones recientes prevalecen."))
    end)

    assert {:ok, proposed} = ConversationState.propose(context, [ctx.model], ctx.guard)
    assert [_, kept_ai, kept_tool, kept_latest] = proposed.messages
    assert kept_ai.tool_calls == ai.tool_calls
    assert kept_tool.tool_call_id == "call_pair"
    assert Message.text(kept_latest) == Message.text(latest)
    assert proposed.summary.covered_sequence == 3
  end

  test "an oversized native-selected summary prefix fails before any provider dispatch", ctx do
    long = for _ <- 1..20, do: Message.user(String.duplicate("synthetic ", 300))

    context = %{
      ctx.context
      | messages: long ++ [List.last(ctx.context.messages)],
        sequences: Enum.to_list(1..21)
    }

    assert {:error, :context_limit} = ConversationState.propose(context, [ctx.model], ctx.guard)
    assert Repo.all(RunRequest) == []
    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 0
  end

  test "cancellation and a small conversation never trigger a summary request", ctx do
    short = %{ctx.context | messages: [List.last(ctx.context.messages)], sequences: [21]}

    assert {:ok, %{messages: [_], summary: nil}} =
             ConversationState.propose(short, [ctx.model], ctx.guard)

    assert :ok = ExecutionGuard.cancel(ctx.guard)
    assert {:error, :cancelled} = ConversationState.propose(ctx.context, [ctx.model], ctx.guard)
    assert Repo.all(RunRequest) == []
  end
end
