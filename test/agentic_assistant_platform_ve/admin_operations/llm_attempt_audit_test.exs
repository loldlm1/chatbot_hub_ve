defmodule AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAuditTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts

  test "provider spend summary is scoped to sibling attempts for the tenant turn" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "BUDGET_PRIVATE_MESSAGE",
               client_turn_id: "attempt-spend-scope",
               enqueue?: false
             )

    assert {:ok, %{turn: other_turn}} =
             Chat.start_widget_turn(other_scope, other_session.public_id, "OTHER_PRIVATE_MESSAGE",
               client_turn_id: "attempt-spend-other",
               enqueue?: false
             )

    failed =
      attempt_fixture(scope, session, turn,
        status: "failed",
        workflow_phase: "planner",
        input_tokens: 80,
        output_tokens: 20,
        provider_usage_total_tokens: 100,
        estimated_cost_micros: 25,
        provider_actual_cost_micros: 20,
        error_type: "invalid_response"
      )

    _succeeded =
      attempt_fixture(scope, session, turn,
        status: "succeeded",
        workflow_phase: "answer",
        input_tokens: 40,
        output_tokens: 10,
        provider_usage_total_tokens: 50,
        estimated_cost_micros: 35,
        provider_actual_cost_micros: 30
      )

    other_attempt =
      attempt_fixture(other_scope, other_session, other_turn,
        status: "failed",
        workflow_phase: "planner",
        input_tokens: 999,
        output_tokens: 1,
        provider_usage_total_tokens: 1_000,
        estimated_cost_micros: 9_999,
        provider_actual_cost_micros: 9_999,
        error_type: "timeout"
      )

    assert {:ok, audit} = LLMAttemptAudit.get(scope, failed.id)

    assert audit.provider_spend.attempt_count == 2
    assert audit.provider_spend.failed_attempt_count == 1
    assert audit.provider_spend.total_provider_tokens == 150
    assert audit.provider_spend.failed_provider_tokens == 100
    assert audit.provider_spend.failed_token_share_percent == 67
    assert audit.provider_spend.estimated_cost_micros == 60
    assert audit.provider_spend.provider_actual_cost_micros == 50
    assert audit.provider_spend.cost_basis == :provider_actual_available
    assert audit.provider_spend.most_expensive_turn.turn_id == turn.public_id

    refute inspect(audit) =~ "OTHER_PRIVATE_MESSAGE"
    assert {:error, :not_found} = LLMAttemptAudit.get(scope, other_attempt.id)
  end

  defp attempt_fixture(scope, session, turn, attrs) do
    attrs = Map.new(attrs)

    metadata = %{
      "workflow_phase" => Map.fetch!(attrs, :workflow_phase),
      "provider_usage_total_tokens" => Map.fetch!(attrs, :provider_usage_total_tokens)
    }

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: turn.user_message_id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: System.unique_integer([:positive]),
        input_hash: :crypto.hash(:sha256, "attempt-spend-#{inspect(attrs)}"),
        input_message_count: 2,
        metadata: metadata
      })

    attempt
    |> Attempt.update_changeset(%{
      status: Map.fetch!(attrs, :status),
      input_tokens: Map.fetch!(attrs, :input_tokens),
      output_tokens: Map.fetch!(attrs, :output_tokens),
      estimated_cost_micros: Map.fetch!(attrs, :estimated_cost_micros),
      provider_actual_cost_micros: Map.fetch!(attrs, :provider_actual_cost_micros),
      error_type: Map.get(attrs, :error_type),
      metadata: metadata
    })
    |> Repo.update!()
  end
end
