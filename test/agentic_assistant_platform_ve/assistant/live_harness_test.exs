defmodule AgenticAssistantPlatformVe.Assistant.LiveHarnessTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.{Assistant, Providers}
  alias AgenticAssistantPlatformVe.Assistant.{LiveBudget, RunRequest}
  alias AgenticAssistantPlatformVe.Assistant.LiveHarness
  alias AgenticAssistantPlatformVe.Providers.Cooldown

  setup do
    scope = scope_fixture()

    {:ok, _} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-primary"
      })

    {:ok, fallback} =
      Providers.connect(
        scope,
        %{role: "fallback", auth_mode: "api_key", model: LiveBudget.model()},
        %{"api_key" => "synthetic-fallback"}
      )

    {:ok, _} = Providers.set_enabled(scope, fallback.id, true)
    bypass = Bypass.open()

    resolver = fn
      %{provider: :openai} ->
        {:error, :provider_unavailable}

      model ->
        {:ok,
         %{
           id: model.connection_id,
           tenant_id: scope.tenant_id,
           provider: :openrouter,
           auth_mode: :api_key,
           api_key: "synthetic-fallback",
           base_url: "http://localhost:#{bypass.port}/v1"
         }}
    end

    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    %{
      scope: scope,
      bypass: bypass,
      opts: [resolve_connection: resolver, cooldown: cooldown, input_token_budget: 4096]
    }
  end

  test "actual native summary and fallback answer wires both carry pinned routing and durable commitments",
       ctx do
    owner = self()

    Bypass.expect(ctx.bypass, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(raw)

      assert body["provider"] == %{
               "only" => ["nebius/fp8"],
               "allow_fallbacks" => false,
               "require_parameters" => true,
               "max_price" => %{"prompt" => 0.1, "completion" => 0.3, "request" => 0}
             }

      send(owner, {:paid_wire, body["stream"] == true})

      if body["stream"] == true do
        sse(conn, [frame(%{"content" => "Prefiere rojo."}), usage(), frame(%{}, "stop")])
      else
        json(conn, Map.put(completion("Prefiere rojo."), "usage", usage()["usage"]))
      end
    end)

    {:ok, budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")

    assert {:ok, result} =
             Assistant.run(
               ctx.scope,
               snapshot(ctx.scope),
               Keyword.put(ctx.opts, :live_acceptance, budget)
             )

    assert result.summary != nil
    assert_receive {:paid_wire, false}
    assert_receive {:paid_wire, true}
    refute_receive {:paid_wire, _}
    assert {:ok, %{requests: 2, unresolved: 0} = status} = LiveBudget.status(ctx.scope, budget)
    assert Decimal.equal?(status.committed_usd, "0.20")

    reported =
      Enum.filter(
        Repo.all(RunRequest),
        &(&1.provider == "openrouter" and &1.dispatched_at != nil)
      )

    assert Enum.all?(reported, &(Map.get(&1, :actual_model) == "gpt-4.1-mini"))

    assert Enum.count(
             Repo.all(RunRequest),
             &(&1.provider == "openrouter" and &1.dispatched_at != nil)
           ) == 2
  end

  test "unknown summary receipt stops before the next actual paid HTTP request", ctx do
    Bypass.expect_once(ctx.bypass, fn conn -> json(conn, completion("Prefiere rojo.")) end)
    {:ok, budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")

    assert {:error, :accounting_unavailable} =
             Assistant.run(
               ctx.scope,
               snapshot(ctx.scope),
               Keyword.put(ctx.opts, :live_acceptance, budget)
             )

    assert {:ok, %{requests: 1, unresolved: 1}} = LiveBudget.status(ctx.scope, budget)
  end

  test "exhausted budget reaches neither answer nor summary HTTP", ctx do
    owner = self()

    Bypass.stub(ctx.bypass, "POST", "/v1/chat/completions", fn conn ->
      send(owner, :unexpected_wire)
      json(conn, completion())
    end)

    {:ok, budget} =
      LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}", limit: "0.05")

    assert {:error, :accounting_unavailable} =
             Assistant.run(
               ctx.scope,
               snapshot(ctx.scope),
               Keyword.put(ctx.opts, :live_acceptance, budget)
             )

    refute_receive :unexpected_wire
    assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
  end

  test "every harness-owned turn is budgeted when another actor has enabled fallback", ctx do
    owner = self()

    Bypass.stub(ctx.bypass, "POST", "/v1/chat/completions", fn conn ->
      send(owner, :unbudgeted_wire)
      json(conn, completion())
    end)

    {:ok, budget} =
      LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}", limit: "0.05")

    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.id,
        session.origin,
        "qa_live_actor_race",
        "Synthetic question"
      )

    assert {:error, :accounting_unavailable} =
             LiveHarness.execute_turn(ctx.scope, turn.id, budget, ctx.opts)

    refute_receive :unbudgeted_wire
    assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
  end

  test "a competing durable runner cannot claim an acceptance turn without its authority", ctx do
    owner = self()

    Bypass.stub(ctx.bypass, "POST", "/v1/chat/completions", fn conn ->
      send(owner, :unbudgeted_worker_wire)
      sse(conn, [frame(%{"content" => "Synthetic"}), usage(), frame(%{}, "stop")])
    end)

    {:ok, _budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")
    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.id,
        session.origin,
        "qa_competing_runner",
        "Synthetic question"
      )

    result = AgenticAssistantPlatformVe.Chat.run_turn(ctx.scope, turn.id, ctx.opts)
    refute_receive :unbudgeted_worker_wire
    assert result == {:error, :live_acceptance_required}
    assert AgenticAssistantPlatformVe.Chat.get_turn(ctx.scope, turn.id).status == "queued"

    assert {:error, :accounting_unavailable} =
             Assistant.run(ctx.scope, snapshot(ctx.scope), ctx.opts)

    refute_receive :unbudgeted_worker_wire
  end

  test "acceptance denies an actual OpenAI API-key wire even after a primary mode change", ctx do
    owner = self()

    Bypass.stub(ctx.bypass, "POST", "/v1/responses", fn conn ->
      send(owner, :api_key_wire)
      json(conn, %{})
    end)

    {:ok, budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: ctx.scope.tenant_id,
         provider: :openai,
         auth_mode: :api_key,
         api_key: "synthetic-private",
         base_url: "http://localhost:#{ctx.bypass.port}/v1"
       }}
    end

    result =
      Assistant.run(
        ctx.scope,
        %{
          snapshot(ctx.scope)
          | messages: [%{sequence: 19, role: "user", content_redacted: "Synthetic"}]
        },
        ctx.opts
        |> Keyword.put(:resolve_connection, resolver)
        |> Keyword.put(:live_acceptance, budget)
      )

    refute_receive :api_key_wire
    assert result == {:error, :forbidden}
    assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
  end

  test "owned task failure durably cancels its turn and waits for its task to stop", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")
    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.id,
        session.origin,
        "qa_owned_timeout",
        "Synthetic question"
      )

    owner = self()

    resolver = fn _ ->
      send(owner, :owned_resolver_waiting)

      receive do
        :never_sent -> {:error, :provider_unavailable}
      end
    end

    assert catch_throw(
             LiveHarness.with_owned_turn(
               ctx.scope,
               turn.id,
               budget,
               Keyword.put(ctx.opts, :resolve_connection, resolver),
               fn task ->
                 assert_receive :owned_resolver_waiting, 2_000
                 send(owner, {:owned_task, task.pid})
                 throw(:synthetic_timeout)
               end
             )
           ) == :synthetic_timeout

    assert_receive {:owned_task, pid}
    refute Process.alive?(pid)
    assert AgenticAssistantPlatformVe.Chat.get_turn(ctx.scope, turn.id).status == "cancelled"
  end

  test "task admission failure durably cancels the already accepted owned turn", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}")
    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.id,
        session.origin,
        "qa_admission_failure",
        "Synthetic question"
      )

    supervisor = AgenticAssistantPlatformVe.Chat.StreamSupervisor

    blockers =
      for _ <- 1..100 do
        {:ok, pid} =
          Task.Supervisor.start_child(supervisor, fn ->
            receive do
              :stop -> :ok
            end
          end)

        pid
      end

    owner = self()

    try do
      assert_raise RuntimeError, ~r/maximum number of tasks/, fn ->
        LiveHarness.with_owned_turn(ctx.scope, turn.id, budget, ctx.opts, fn _ ->
          send(owner, :unexpected_callback)
        end)
      end

      refute_received :unexpected_callback
      assert AgenticAssistantPlatformVe.Chat.get_turn(ctx.scope, turn.id).status == "cancelled"
      assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
    after
      Enum.each(blockers, &Task.Supervisor.terminate_child(supervisor, &1))
    end

    assert Task.Supervisor.children(supervisor) == []
  end

  test "competing worker snoozes before claim so recovery preserves acceptance work", ctx do
    {:ok, budget} =
      LiveBudget.open(ctx.scope, "qa_live_#{System.unique_integer([:positive])}", limit: "0.05")

    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.id,
        session.origin,
        "qa_worker_recovery",
        "Synthetic question"
      )

    job =
      Repo.get_by!(Oban.Job,
        args: %{
          "tenant_id" => ctx.scope.tenant_id,
          "chat_turn_id" => turn.id,
          "expected_generation" => 0,
          "retry_count" => 0
        }
      )

    assert {:snooze, 1} = AgenticAssistantPlatformVe.Chat.Workers.TurnWorker.perform(job)
    assert {:ok, 0} = AgenticAssistantPlatformVe.Chat.Recovery.run(tenant_id: ctx.scope.tenant_id)
    assert AgenticAssistantPlatformVe.Chat.get_turn(ctx.scope, turn.id).status == "queued"

    assert {:error, :accounting_unavailable} =
             LiveHarness.execute_turn(ctx.scope, turn.id, budget, ctx.opts)

    assert AgenticAssistantPlatformVe.Chat.get_turn(ctx.scope, turn.id).status == "failed"
  end

  defp usage,
    do: %{
      "choices" => [],
      "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3, "cost" => 0.001}
    }

  defp snapshot(scope) do
    messages =
      for n <- 1..18,
          do: %{
            sequence: n,
            role: if(rem(n, 2) == 1, do: "user", else: "assistant"),
            content_redacted: String.duplicate("Preferencia sintética de color azul. ", 9)
          }

    %{
      tenant_id: scope.tenant_id,
      session_public_id: "chat_sess_live_fixture",
      turn_public_id: "chat_turn_live_fixture",
      attempt: 1,
      version: 9,
      last_sequence: 19,
      messages:
        messages ++
          [
            %{
              sequence: 19,
              role: "user",
              content_redacted: "Ahora prefiero rojo. ¿Qué color prefiero?"
            }
          ]
    }
  end
end
