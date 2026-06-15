defmodule AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunnerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunner
  alias AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapter
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  defmodule SlowProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      Process.sleep(50)
      {:error, Error.timeout("late provider timeout")}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule TimeoutThenFallbackSuccessProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      if request.model == "openai/gpt-oss-20b" do
        {:ok,
         %Response{
           content:
             Jason.encode!(%{
               "answer_text" => "Respuesta desde la segunda ruta ordenada.",
               "card_mode" => "none",
               "selected_products" => []
             }),
           provider: "openrouter",
           model: request.model,
           latency_ms: 13,
           usage: Usage.new(%{input_tokens: 12, output_tokens: 6}),
           metadata: %{"finish_reason" => "stop"}
         }}
      else
        {:error,
         Error.timeout("Provider timed out", %{
           "transport_reason" => "recv_timeout"
         })}
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule InvalidContractProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      {:ok,
       %Response{
         content: "not valid json",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 9, output_tokens: 3})
       }}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  test "marks the attempt failed when the provider call guard times out" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")

    assert {:error, %{attempts: [failed_attempt], reason: error}} =
             complete_phase(
               scope,
               session,
               user_message,
               strict_openrouter_request(scope, session),
               openrouter_opts(
                 provider_module: SlowProvider,
                 provider_call_timeout_ms: 10,
                 reasoning_policy: "request_metadata"
               )
             )

    assert error.type == :timeout
    assert error.metadata["timeout_layer"] == "provider_call_guard"
    assert failed_attempt.status == "failed"
    assert failed_attempt.error_type == "timeout"
    assert failed_attempt.metadata["timeout_layer"] == "provider_call_guard"
    assert failed_attempt.metadata["configured_timeout_ms"] == 10
    assert failed_attempt.metadata["response_retry_decision"] == "terminal_phase_failure"
  end

  test "falls back to the next ordered route after a transport timeout" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")

    assert {:ok, response, fallback_attempt, [failed_attempt]} =
             complete_phase(
               scope,
               session,
               user_message,
               strict_openrouter_request(scope, session),
               openrouter_opts(
                 provider_module: TimeoutThenFallbackSuccessProvider,
                 route_ids: [
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/openai/gpt-oss-20b"
                 ],
                 reasoning_policy: "request_metadata"
               )
             )

    assert response.content =~ "segunda ruta ordenada"
    assert failed_attempt.status == "failed"
    assert failed_attempt.error_type == "timeout"
    assert failed_attempt.metadata["response_retry_decision"] == "ordered_route_fallback"
    assert failed_attempt.metadata["ordered_route_fallback_reason"] == "timeout"
    assert failed_attempt.metadata["ordered_route_index"] == 1
    assert failed_attempt.metadata["ordered_route_count"] == 2
    assert failed_attempt.metadata["ordered_route_exhausted"] == true

    assert fallback_attempt.status == "started"
    assert fallback_attempt.model == "openai/gpt-oss-20b"
    assert fallback_attempt.attempt_number == 2
    assert fallback_attempt.metadata["retry_policy"] == "ordered_route_fallback"
    assert fallback_attempt.metadata["route_candidate_index"] == 2
    assert fallback_attempt.metadata["ordered_route_index"] == 2
    assert fallback_attempt.metadata["ordered_route_count"] == 2
    assert fallback_attempt.metadata["ordered_route_fallback_reason"] == "timeout"
  end

  test "strict runtime failed-attempt guard blocks repeated provider spending" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")

    assert {:error, %{attempts: [contract_attempt, guard_attempt], reason: reason}} =
             complete_strict_phase(
               scope,
               session,
               user_message,
               strict_openrouter_request(scope, session),
               openrouter_opts(
                 provider_module: InvalidContractProvider,
                 llm_response_retry_budget: 1,
                 max_failed_phase_attempts: 1,
                 reasoning_policy: "request_metadata"
               ),
               fn _response ->
                 {:error,
                  Error.invalid_response("Assistant answer contract is invalid JSON", %{
                    "contract_failure" => "invalid_json"
                  })}
               end
             )

    assert reason.type == :budget_exceeded
    assert reason.metadata["failure_category"] == "retry_economics"
    assert reason.metadata["contract_failure"] == "failed_attempt_guardrail_exceeded"

    assert contract_attempt.status == "failed"
    assert contract_attempt.error_type == "invalid_response"
    assert contract_attempt.input_tokens == 9
    assert contract_attempt.output_tokens == 3
    assert contract_attempt.metadata["response_retry_decision"] == "route_retry"

    assert guard_attempt.status == "failed"
    assert guard_attempt.error_type == "budget_exceeded"
    assert guard_attempt.input_tokens in [nil, 0]
    assert guard_attempt.output_tokens in [nil, 0]
    assert guard_attempt.metadata["failure_category"] == "retry_economics"
    assert guard_attempt.metadata["contract_failure"] == "failed_attempt_guardrail_exceeded"
    assert guard_attempt.metadata["retry_economics"] == "failed_attempt_count_guard"
    assert guard_attempt.metadata["failed_attempt_count"] == 1
    assert guard_attempt.metadata["max_failed_attempts"] == 1
    assert guard_attempt.metadata["response_retry_decision"] == "terminal_phase_failure"
  end

  defp complete_phase(scope, session, user_message, request, llm_opts) do
    AttemptRunner.complete_phase(%{
      scope: scope,
      session: session,
      user_message: user_message,
      request: request,
      llm_opts: llm_opts,
      grounding_context: nil,
      retrieval_trace: nil,
      attempt_number: 1
    })
  end

  defp complete_strict_phase(scope, session, user_message, request, llm_opts, validator) do
    ChatAttemptRuntimeAdapter.complete_phase(%{
      scope: scope,
      session: session,
      user_message: user_message,
      request: request,
      llm_opts: llm_opts,
      grounding_context: nil,
      retrieval_trace: nil,
      attempt_number: 1,
      validator: validator
    })
  end

  defp strict_openrouter_request(scope, session) do
    Request.new!(scope, %{
      session_public_id: session.public_id,
      model: "openai/gpt-oss-120b",
      messages: [LLMMessage.new!(:user, "Dame una recomendacion")],
      metadata: %{
        "input_hash" => :crypto.hash(:sha256, "prompt"),
        "input_message_count" => 1,
        "workflow_phase" => "answer",
        "reasoning" => %{effort: "medium", exclude: true},
        "response_format" => RecommendationPresentation.response_format()
      }
    })
  end

  defp openrouter_opts(extra_opts) do
    [
      provider: :openrouter,
      model: "openai/gpt-oss-120b",
      models: ["openai/gpt-oss-120b"],
      provider_policy: %{require_parameters: true},
      skip_budget: true,
      provider_pacing: false
    ]
    |> Keyword.merge(extra_opts)
  end
end
