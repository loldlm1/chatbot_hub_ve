defmodule AgenticAssistantPlatformVe.Assistant.WireAuditTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Assistant.{Audit, ExecutionGuard, RunRequest}
  alias AgenticAssistantPlatformVe.Providers.{Model, Cooldown}
  alias BeamWeaver.Core.Message

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    {:ok, run} =
      Audit.start(scope, %{
        session_public_id: "chat_sess_fixture",
        turn_public_id: "chat_turn_fixture",
        attempt: 1,
        config_hash: String.duplicate("b", 64)
      })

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
    %{scope: scope, model: model, run: run, bypass: bypass, guard: guard}
  end

  test "actual sync dispatch and known usage persist exactly once before returning", ctx do
    Bypass.expect_once(ctx.bypass, &json(&1, completion()))

    assert {:ok, _} =
             Model.invoke(ctx.model, [Message.user("Synthetic")],
               context: %{assistant_guard: ctx.guard}
             )

    assert [request] = requests(ctx.run)
    assert request.status == "completed"
    assert request.dispatched_at != nil
    assert request.input_tokens == 12
    assert request.output_tokens == 3
    assert request.provider_cost == nil
  end

  test "a cancelled streamed consumer retains received usage and never fabricates completion",
       ctx do
    Bypass.expect_once(ctx.bypass, fn conn ->
      sse(conn, [
        frame(%{"content" => "Ho"}),
        %{"id" => "fixture-response", "choices" => [], "usage" => %{"prompt_tokens" => 12}},
        frame(%{}, "stop")
      ])
    end)

    {:ok, stream} =
      Model.stream_typed_events(ctx.model, [Message.user("Synthetic")],
        context: %{assistant_guard: ctx.guard}
      )

    assert [_] = Enum.take(stream, 1)
    assert [request] = requests(ctx.run)
    assert request.input_tokens == 12
    assert request.output_tokens == nil
    assert request.status == "cancelled"
    assert request.provider_cost == nil
  end

  test "audit failure blocks the real wire and is never eligible for fallback", ctx do
    Repo.delete!(ctx.run)

    assert {:error, %BeamWeaver.Core.Error{type: :accounting_unavailable}} =
             Model.invoke(ctx.model, [Message.user("Synthetic")],
               context: %{assistant_guard: ctx.guard}
             )

    assert ExecutionGuard.snapshot(ctx.guard).dispatched == 0
    assert requests(ctx.run) == []
  end

  defp requests(run), do: Repo.all(from(r in RunRequest, where: r.run_id == ^run.id))
end
