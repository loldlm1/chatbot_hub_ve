defmodule AgenticAssistantPlatformVe.Workers.OpenRouterGenerationReconciliationWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.Event
  alias AgenticAssistantPlatformVe.Workers.OpenRouterGenerationReconciliationWorker

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "reconciles a tenant-scoped OpenRouter attempt idempotently", %{bypass: bypass} do
    scope = scope_fixture()
    attempt = succeeded_openrouter_attempt(scope, generation_id: "gen_reconcile_1")

    Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
      json(conn, 200, %{
        "data" => %{
          "id" => "gen_reconcile_1",
          "provider_name" => "Nebius",
          "finish_reason" => "stop",
          "native_tokens_prompt" => 40,
          "native_tokens_completion" => 8,
          "native_tokens_reasoning" => 2,
          "total_cost" => "0.000048"
        }
      })
    end)

    assert {:ok, reconciled} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               attempt,
               opts(bypass)
             )

    assert reconciled.provider_actual_cost_micros == 48
    assert reconciled.metadata["usage_source"] == "openrouter_generation"
    assert reconciled.metadata["generation_reconciliation_status"] == "succeeded"
    assert reconciled.metadata["generation_provider_name"] == "Nebius"

    event = Repo.get_by!(Event, idempotency_key: "llm_attempt:#{attempt.id}:succeeded")
    assert event.provider_actual_cost_micros == 48
    assert event.metadata["usage_source"] == "openrouter_generation"

    assert {:ok, :skipped} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               reconciled,
               opts(bypass)
             )
  end

  test "skips fake providers and OpenRouter attempts without generation ids", %{bypass: bypass} do
    scope = scope_fixture()
    fake_attempt = succeeded_fake_attempt(scope)
    openrouter_without_id = succeeded_openrouter_attempt(scope, generation_id: nil)

    assert {:ok, :skipped} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               fake_attempt,
               opts(bypass)
             )

    assert {:ok, :skipped} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               openrouter_without_id,
               opts(bypass)
             )
  end

  test "marks non-retryable generation lookup failures without retrying", %{bypass: bypass} do
    scope = scope_fixture()
    attempt = succeeded_openrouter_attempt(scope, generation_id: "gen_missing")

    Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
      json(conn, 404, %{"error" => %{"message" => "Not found"}})
    end)

    assert {:cancel, _reason} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               attempt,
               opts(bypass)
             )

    reloaded = Repo.get!(AgenticAssistantPlatformVe.LLM.Attempt, attempt.id)
    assert reloaded.metadata["generation_reconciliation_status"] == "not_found"
    assert reloaded.metadata["generation_reconciliation_error_type"] == "invalid_request"
    assert reloaded.metadata["generation_reconciliation_error_status"] == 404
  end

  test "returns retryable errors for rate limits and provider failures", %{bypass: bypass} do
    scope = scope_fixture()
    attempt = succeeded_openrouter_attempt(scope, generation_id: "gen_retry")

    Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
      json(conn, 429, %{"error" => %{"message" => "Slow down"}})
    end)

    assert {:error, _reason} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               scope,
               attempt,
               opts(bypass)
             )

    reloaded = Repo.get!(AgenticAssistantPlatformVe.LLM.Attempt, attempt.id)
    refute reloaded.metadata["generation_reconciliation_status"] == "failed"
  end

  test "enforces tenant scope before reconciliation", %{bypass: bypass} do
    scope = scope_fixture()
    other_scope = scope_fixture()
    attempt = succeeded_openrouter_attempt(scope, generation_id: "gen_tenant")

    assert {:error, :not_found} =
             OpenRouterGenerationReconciliationWorker.reconcile_attempt(
               other_scope,
               attempt,
               opts(bypass)
             )
  end

  defp succeeded_openrouter_attempt(scope, opts) do
    generation_id = Keyword.fetch!(opts, :generation_id)
    attempt = started_attempt(scope, "openrouter", "openai/gpt-oss-120b")
    metadata = if generation_id, do: %{"generation_id" => generation_id}, else: %{}

    assert {:ok, succeeded} =
             Attempts.mark_intermediate_succeeded(
               scope,
               attempt,
               %Response{
                 content: "Respuesta",
                 provider: "openrouter",
                 model: "openai/gpt-oss-120b",
                 usage: Usage.new(%{input_tokens: 4, output_tokens: 1}),
                 metadata: metadata
               },
               %{"workflow_phase" => "answer"}
             )

    succeeded
  end

  defp succeeded_fake_attempt(scope) do
    attempt = started_attempt(scope, "fake", "fake:test")

    assert {:ok, succeeded} =
             Attempts.mark_intermediate_succeeded(
               scope,
               attempt,
               %Response{
                 content: "Respuesta",
                 provider: "fake",
                 model: "fake:test",
                 usage: Usage.new(%{input_tokens: 4, output_tokens: 1})
               },
               %{"workflow_phase" => "answer"}
             )

    succeeded
  end

  defp started_attempt(scope, provider, model) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "reconcile_#{System.unique_integer([:positive])}"
             )

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: provider,
               model: model,
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "#{provider}:#{model}:#{turn.id}"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "answer"}
             })

    attempt
  end

  defp opts(bypass) do
    [
      base_url: "http://localhost:#{bypass.port}",
      api_key: "sk-test",
      receive_timeout: 5_000
    ]
  end

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
