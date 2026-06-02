defmodule ChatbotHubVe.Chat.Runtime.AttemptRunnerTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.AttemptRunner
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  defmodule OpenRouterMissingContentThenSuccessOnFallbackProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      if request.model == "openai/gpt-oss-20b" do
        {:ok,
         %Response{
           content:
             Jason.encode!(%{
               "answer_text" => "Respuesta estructurada con razonamiento preservado.",
               "card_mode" => "none",
               "selected_products" => []
             }),
           provider: "openrouter",
           model: request.model,
           latency_ms: 14,
           usage: Usage.new(%{input_tokens: 11, output_tokens: 7}),
           metadata: %{"finish_reason" => "stop"}
         }}
      else
        {:error,
         Error.invalid_response("OpenRouter response did not match the hub response shape", %{
           "contract_failure" => "missing_message_content",
           "response_parse_error" => "missing_content",
           "finish_reason" => "stop",
           "message_content_type" => "string",
           "message_content_length" => 0,
           "provider_usage_input_tokens" => 9,
           "provider_usage_output_tokens" => 3
         })}
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule OpenRouterRefusalProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      {:error,
       Error.invalid_response("OpenRouter response did not match the hub response shape", %{
         "contract_failure" => "missing_message_content",
         "response_parse_error" => "missing_content",
         "finish_reason" => "stop",
         "message_refusal_present" => true
       })}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule OpenRouterAlwaysMissingContentProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      {:error,
       Error.invalid_response("OpenRouter response did not match the hub response shape", %{
         "contract_failure" => "missing_message_content",
         "response_parse_error" => "missing_content",
         "finish_reason" => "stop",
         "message_content_type" => "string",
         "message_content_length" => 0
       })}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule BlankAnswerThenSuccessProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      case Process.get(:blank_answer_retry_seen?) do
        true ->
          {:ok,
           %Response{
             content:
               Jason.encode!(%{
                 "answer_text" => "Respuesta estructurada despues de reintentar.",
                 "card_mode" => "none",
                 "selected_products" => []
               }),
             provider: "openrouter",
             model: request.model,
             latency_ms: 21,
             usage: Usage.new(%{input_tokens: 13, output_tokens: 9}),
             metadata: %{"finish_reason" => "stop"}
           }}

        _other ->
          Process.put(:blank_answer_retry_seen?, true)

          {:error,
           Error.invalid_response("Assistant answer text is missing", %{
             "contract_failure" => "blank_answer_text"
           })}
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule TruncatedStructuredOutputThenSuccessProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      case Process.get(:truncated_structured_retry_seen?) do
        true ->
          {:ok,
           %Response{
             content:
               Jason.encode!(%{
                 "answer_text" => "Respuesta estructurada despues de reintentar truncamiento.",
                 "card_mode" => "none",
                 "selected_products" => []
               }),
             provider: "openrouter",
             model: request.model,
             latency_ms: 21,
             usage: Usage.new(%{input_tokens: 13, output_tokens: 9}),
             metadata: %{"finish_reason" => "stop"}
           }}

        _other ->
          Process.put(:truncated_structured_retry_seen?, true)

          {:error,
           Error.invalid_response("OpenRouter response did not match the hub response shape", %{
             "contract_failure" => "structured_output_truncated_no_content",
             "response_parse_error" => "missing_content",
             "finish_reason" => "length",
             "provider_usage_input_tokens" => 1707,
             "provider_usage_output_tokens" => 4096
           })}
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule SlowProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      Process.sleep(50)
      {:error, Error.timeout("late provider timeout")}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule TimeoutThenFallbackSuccessProvider do
    @behaviour ChatbotHubVe.LLM.Provider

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

  test "fails OpenRouter missing content without degrading reasoning when no fallback candidate exists" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")

    request =
      Request.new!(scope, %{
        session_public_id: session.public_id,
        model: "openai/gpt-oss-120b",
        messages: [LLMMessage.new!(:user, "Dame una recomendacion")],
        metadata: %{
          "input_hash" => :crypto.hash(:sha256, "prompt"),
          "input_message_count" => 1,
          "workflow_phase" => "answer",
          "reasoning" => %{effort: "medium", exclude: false},
          "response_format" => RecommendationPresentation.response_format()
        }
      })

    llm_opts = [
      provider: :openrouter,
      provider_module: OpenRouterMissingContentThenSuccessOnFallbackProvider,
      model: "openai/gpt-oss-120b",
      models: ["openai/gpt-oss-120b"],
      provider_policy: %{require_parameters: true},
      reasoning_policy: "request_metadata",
      llm_response_retry_budget: 0,
      skip_budget: true,
      provider_pacing: false
    ]

    assert {:error, %{attempts: [failed_attempt], reason: error}} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert error.metadata["response_retry_decision"] == "terminal_phase_failure"
    assert error.metadata["terminal_failure_reason"] == "missing_message_content"
    assert error.metadata["reasoning_preserved"] == true
    assert failed_attempt.status == "failed"
    assert failed_attempt.attempt_number == 1
    assert failed_attempt.metadata["reasoning_enabled"] == true
    assert failed_attempt.metadata["reasoning_policy"] == "request_metadata"
    assert failed_attempt.metadata["contract_failure"] == "missing_message_content"
    assert failed_attempt.metadata["response_retry_decision"] == "terminal_phase_failure"
    assert failed_attempt.metadata["terminal_failure_reason"] == "missing_message_content"
    assert failed_attempt.metadata["reasoning_preserved"] == true

    refute failed_attempt.metadata["reasoning_policy"] ==
             "disabled_after_openrouter_missing_content"
  end

  test "retries OpenRouter missing content on the same route before the next ordered route" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: OpenRouterMissingContentThenSuccessOnFallbackProvider,
        route_ids: ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"],
        llm_response_retry_budget: 1,
        reasoning_policy: "request_metadata"
      )

    assert {:ok, response, fallback_attempt, [first_failed_attempt, retry_failed_attempt]} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert response.content =~ "razonamiento preservado"
    assert first_failed_attempt.status == "failed"
    assert first_failed_attempt.attempt_number == 1
    assert first_failed_attempt.model == "openai/gpt-oss-120b"
    assert first_failed_attempt.metadata["reasoning_enabled"] == true
    assert first_failed_attempt.metadata["response_retry_decision"] == "route_retry"
    assert first_failed_attempt.metadata["llm_response_retry_remaining"] == 1
    assert first_failed_attempt.metadata["route_candidate_role"] == "primary"
    assert first_failed_attempt.metadata["ordered_route_index"] == 1
    assert first_failed_attempt.metadata["ordered_route_count"] == 2
    assert first_failed_attempt.metadata["route_retry_index"] == 0
    assert first_failed_attempt.metadata["route_retry_budget"] == 1
    assert first_failed_attempt.metadata["ordered_route_exhausted"] == false

    assert retry_failed_attempt.status == "failed"
    assert retry_failed_attempt.attempt_number == 2
    assert retry_failed_attempt.model == "openai/gpt-oss-120b"
    assert retry_failed_attempt.metadata["retry_policy"] == "structured_contract_retry"
    assert retry_failed_attempt.metadata["response_retry_decision"] == "ordered_route_fallback"
    assert retry_failed_attempt.metadata["llm_response_retry_remaining"] == 0
    assert retry_failed_attempt.metadata["route_candidate_role"] == "primary"
    assert retry_failed_attempt.metadata["ordered_route_index"] == 1
    assert retry_failed_attempt.metadata["ordered_route_count"] == 2
    assert retry_failed_attempt.metadata["route_retry_index"] == 1
    assert retry_failed_attempt.metadata["route_retry_budget"] == 1
    assert retry_failed_attempt.metadata["ordered_route_exhausted"] == true

    assert retry_failed_attempt.metadata["ordered_route_fallback_reason"] ==
             "missing_message_content"

    assert fallback_attempt.status == "started"
    assert fallback_attempt.model == "openai/gpt-oss-20b"
    assert fallback_attempt.attempt_number == 3
    assert fallback_attempt.metadata["retry_policy"] == "ordered_route_fallback"

    assert fallback_attempt.metadata["reasoning_enabled"] == true
    assert fallback_attempt.metadata["reasoning_preserved"] == true
    assert fallback_attempt.metadata["llm_response_retry_remaining"] == 1
    assert fallback_attempt.metadata["route_candidate_role"] == "primary"
    assert fallback_attempt.metadata["route_candidate_index"] == 2
    assert fallback_attempt.metadata["ordered_route_index"] == 2
    assert fallback_attempt.metadata["ordered_route_count"] == 2
    assert fallback_attempt.metadata["route_retry_index"] == 0
    assert fallback_attempt.metadata["route_retry_budget"] == 1
    assert fallback_attempt.metadata["ordered_route_fallback_reason"] == "missing_message_content"

    refute Enum.any?(
             [first_failed_attempt, retry_failed_attempt, fallback_attempt],
             &(&1.metadata["route_candidate_role"] == "model_fallback")
           )
  end

  test "uses one attempt per ordered route when response retry budget is zero" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: OpenRouterMissingContentThenSuccessOnFallbackProvider,
        route_ids: ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"],
        llm_response_retry_budget: 0,
        reasoning_policy: "request_metadata"
      )

    assert {:ok, response, fallback_attempt, [failed_attempt]} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert response.content =~ "razonamiento preservado"
    assert failed_attempt.metadata["response_retry_decision"] == "ordered_route_fallback"
    assert failed_attempt.metadata["llm_response_retry_budget"] == 0
    assert failed_attempt.metadata["llm_response_retry_remaining"] == 0
    assert failed_attempt.metadata["ordered_route_index"] == 1
    assert failed_attempt.metadata["ordered_route_count"] == 2
    assert failed_attempt.metadata["route_retry_index"] == 0
    assert failed_attempt.metadata["route_retry_budget"] == 0
    assert failed_attempt.metadata["ordered_route_exhausted"] == true
    assert failed_attempt.metadata["ordered_route_fallback_reason"] == "missing_message_content"
    assert fallback_attempt.model == "openai/gpt-oss-20b"
    assert fallback_attempt.attempt_number == 2
    assert fallback_attempt.metadata["llm_response_retry_budget"] == 0
    assert fallback_attempt.metadata["llm_response_retry_remaining"] == 0
    assert fallback_attempt.metadata["route_candidate_role"] == "primary"
    assert fallback_attempt.metadata["ordered_route_index"] == 2
    assert fallback_attempt.metadata["ordered_route_count"] == 2
    assert fallback_attempt.metadata["route_retry_index"] == 0
    assert fallback_attempt.metadata["route_retry_budget"] == 0
  end

  test "caps strict schema failures at routes times retry budget plus first attempt" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: OpenRouterAlwaysMissingContentProvider,
        route_ids: [
          "openrouter/openai/gpt-oss-120b",
          "openrouter/openai/gpt-oss-20b",
          "openrouter/google/gemma-4-26b-a4b-it"
        ],
        llm_response_retry_budget: 1,
        reasoning_policy: "request_metadata"
      )

    assert {:error, %{attempts: failed_attempts, reason: error}} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert length(failed_attempts) == 6

    assert Enum.map(failed_attempts, & &1.model) == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b",
             "openai/gpt-oss-20b",
             "google/gemma-4-26b-a4b-it",
             "google/gemma-4-26b-a4b-it"
           ]

    assert Enum.map(failed_attempts, & &1.attempt_number) == Enum.to_list(1..6)

    assert Enum.map(failed_attempts, & &1.metadata["llm_response_retry_remaining"]) == [
             1,
             0,
             1,
             0,
             1,
             0
           ]

    assert Enum.map(failed_attempts, & &1.metadata["response_retry_decision"]) == [
             "route_retry",
             "ordered_route_fallback",
             "route_retry",
             "ordered_route_fallback",
             "route_retry",
             "terminal_phase_failure"
           ]

    assert Enum.all?(failed_attempts, &(&1.metadata["route_candidate_role"] == "primary"))
    assert Enum.map(failed_attempts, & &1.metadata["ordered_route_index"]) == [1, 1, 2, 2, 3, 3]
    assert Enum.map(failed_attempts, & &1.metadata["ordered_route_count"]) == [3, 3, 3, 3, 3, 3]
    assert Enum.map(failed_attempts, & &1.metadata["route_retry_index"]) == [0, 1, 0, 1, 0, 1]
    assert Enum.map(failed_attempts, & &1.metadata["route_retry_budget"]) == [1, 1, 1, 1, 1, 1]

    assert List.last(failed_attempts).metadata["terminal_failure_reason"] ==
             "missing_message_content"

    assert error.metadata["response_retry_decision"] == "terminal_phase_failure"
    assert error.metadata["terminal_failure_reason"] == "missing_message_content"
  end

  test "does not degrade OpenRouter strict structured output when refusal is present" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Contenido sensible")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: OpenRouterRefusalProvider,
        reasoning_policy: "request_metadata"
      )

    assert {:error, %{attempts: [failed_attempt], reason: error}} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert error.metadata["message_refusal_present"] == true
    assert failed_attempt.metadata["reasoning_enabled"] == true
    assert failed_attempt.attempt_number == 1
  end

  test "retries blank structured answer once on the same strict route" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts = openrouter_opts(provider_module: BlankAnswerThenSuccessProvider)

    Process.delete(:blank_answer_retry_seen?)

    assert {:ok, response, retry_attempt, [failed_attempt]} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert response.content =~ "Respuesta estructurada"
    assert failed_attempt.status == "failed"
    assert failed_attempt.metadata["contract_failure"] == "blank_answer_text"

    assert retry_attempt.status == "started"
    assert retry_attempt.attempt_number == 2
    assert retry_attempt.metadata["retry_attempt"] == true
    assert retry_attempt.metadata["retry_policy"] == "structured_contract_retry"
  after
    Process.delete(:blank_answer_retry_seen?)
  end

  test "retries truncated strict structured output once on the same OpenRouter route" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: TruncatedStructuredOutputThenSuccessProvider,
        reasoning_policy: "request_metadata"
      )

    Process.delete(:truncated_structured_retry_seen?)

    assert {:ok, response, retry_attempt, [failed_attempt]} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert response.content =~ "truncamiento"
    assert failed_attempt.status == "failed"
    assert failed_attempt.metadata["contract_failure"] == "structured_output_truncated_no_content"
    assert failed_attempt.metadata["failure_category"] == "structured_output_truncated"

    assert retry_attempt.status == "started"
    assert retry_attempt.attempt_number == 2
    assert retry_attempt.metadata["retry_attempt"] == true
    assert retry_attempt.metadata["retry_policy"] == "structured_contract_retry"
  after
    Process.delete(:truncated_structured_retry_seen?)
  end

  test "does not retry blank structured answer when response retry budget is zero" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: BlankAnswerThenSuccessProvider,
        llm_response_retry_budget: 0
      )

    Process.delete(:blank_answer_retry_seen?)

    assert {:error, %{attempts: [failed_attempt], reason: error}} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert error.metadata["contract_failure"] == "blank_answer_text"
    assert failed_attempt.metadata["llm_response_retry_budget"] == 0
    assert failed_attempt.metadata["llm_response_retry_remaining"] == 0
  after
    Process.delete(:blank_answer_retry_seen?)
  end

  test "marks the attempt failed when the provider call guard times out" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: SlowProvider,
        provider_call_timeout_ms: 10,
        reasoning_policy: "request_metadata"
      )

    assert {:error, %{attempts: [failed_attempt], reason: error}} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
             )

    assert error.type == :timeout
    assert error.metadata["timeout_layer"] == "provider_call_guard"
    assert failed_attempt.status == "failed"
    assert failed_attempt.error_type == "timeout"
    assert failed_attempt.metadata["timeout_layer"] == "provider_call_guard"
    assert failed_attempt.metadata["configured_timeout_ms"] == 10
  end

  test "falls back to the next ordered route after a timeout" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Dame una recomendacion")
    request = strict_openrouter_request(scope, session)

    llm_opts =
      openrouter_opts(
        provider_module: TimeoutThenFallbackSuccessProvider,
        route_ids: ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"],
        llm_response_retry_budget: 0,
        reasoning_policy: "request_metadata"
      )

    assert {:ok, response, fallback_attempt, [failed_attempt]} =
             AttemptRunner.complete_phase_with_fallback(
               scope,
               session,
               user_message,
               request,
               llm_opts,
               nil,
               nil,
               1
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

  defp strict_openrouter_request(scope, session) do
    Request.new!(scope, %{
      session_public_id: session.public_id,
      model: "openai/gpt-oss-120b",
      messages: [LLMMessage.new!(:user, "Dame una recomendacion")],
      metadata: %{
        "input_hash" => :crypto.hash(:sha256, "prompt"),
        "input_message_count" => 1,
        "workflow_phase" => "answer",
        "reasoning" => %{effort: "medium", exclude: false},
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
