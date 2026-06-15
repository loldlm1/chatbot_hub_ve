defmodule AgenticAssistantPlatformVe.LLM.AttemptRuntimeRetryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Run
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  @primary_route "openrouter/deepseek/deepseek-v4-flash"
  @fallback_route "openrouter/google/gemini-3.1-flash-lite"

  defmodule InvalidJsonPrimaryThenFallbackProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{model: "google/gemini-3.1-flash-lite"} = request, _opts) do
      response(request, Jason.encode!(%{"ok" => true, "route" => "fallback"}))
    end

    def complete(%Request{} = request, _opts) do
      response(request, "{invalid-json")
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}

    defp response(%Request{} = request, content) do
      Response.new(%{
        content: content,
        provider: "openrouter",
        model: request.model,
        usage: Usage.new(%{input_tokens: 10, output_tokens: 5}),
        latency_ms: 1
      })
    end
  end

  defmodule TimeoutPrimaryThenFallbackProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{model: "google/gemini-3.1-flash-lite"} = request, _opts) do
      Response.new(%{
        content: Jason.encode!(%{"ok" => true, "route" => "fallback"}),
        provider: "openrouter",
        model: request.model,
        usage: Usage.new(%{input_tokens: 8, output_tokens: 4}),
        latency_ms: 1
      })
    end

    def complete(_request, _opts), do: {:error, Error.timeout("Provider timed out")}

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule RefusalProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      {:error,
       Error.invalid_response("Provider refusal", %{
         "contract_failure" => "missing_message_content",
         "message_refusal_present" => true
       })}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  test "retries primary invalid JSON once then succeeds on ordered route fallback" do
    assert {:ok, %Run{} = run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               base_openrouter_opts(InvalidJsonPrimaryThenFallbackProvider),
               validator: &json_validator/1
             )

    assert run.status == :succeeded
    assert length(run.attempts) == 3

    [first, second, third] = run.attempts
    assert first.status == :contract_error
    assert first.plan.route_id == @primary_route
    assert first.plan.route_retry_index == 0

    assert second.status == :contract_error
    assert second.plan.route_id == @primary_route
    assert second.plan.retry_policy == "structured_contract_retry"
    assert second.plan.route_retry_index == 1
    assert second.plan.phase_retry_index == 1

    assert third.status == :succeeded
    assert third.plan.route_id == @fallback_route
    assert third.plan.retry_policy == "ordered_route_fallback"
    assert third.plan.fallback == true
    assert third.plan.fallback_from_route_id == @primary_route
    assert third.plan.fallback_reason == "invalid_json"
    assert third.normalized == %{"ok" => true, "route" => "fallback"}

    assert run.pinned_route.route_id == @fallback_route
    assert run.metadata["winning_route_id"] == @fallback_route

    assert Enum.map(run.decisions, & &1["retry_policy"]) == [
             "structured_contract_retry",
             "ordered_route_fallback"
           ]
  end

  test "provider timeout falls back to the next ordered route without same-route retry" do
    assert {:ok, %Run{} = run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               base_openrouter_opts(TimeoutPrimaryThenFallbackProvider),
               validator: &json_validator/1
             )

    assert length(run.attempts) == 2
    [first, second] = run.attempts
    assert first.status == :provider_error
    assert first.error.type == :timeout
    assert second.status == :succeeded
    assert second.plan.route_id == @fallback_route
    assert Enum.map(run.decisions, & &1["retry_policy"]) == ["ordered_route_fallback"]
  end

  test "message refusal stops without ordered route fallback" do
    assert {:error, %Run{} = run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               base_openrouter_opts(RefusalProvider),
               validator: &json_validator/1
             )

    assert run.status == :failed
    assert length(run.attempts) == 1
    assert run.result.classification.message_refusal == true
    assert run.decisions == [%{"reason" => "message_refusal", "retry_policy" => "stop"}]
  end

  test "an explicit lower max attempts cap is honored" do
    assert {:error, %Run{} = run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               base_openrouter_opts(InvalidJsonPrimaryThenFallbackProvider),
               validator: &json_validator/1,
               max_attempts: 1
             )

    assert length(run.attempts) == 1
    assert run.metadata["terminal_reason"] == "max_attempts_reached"
  end

  defp base_openrouter_opts(provider_module) do
    [
      provider: :openrouter,
      provider_module: provider_module,
      route_ids: [@primary_route, @fallback_route],
      response_format: PlannerDecision.response_format(),
      structured_outputs: true,
      llm_response_retry_budget: 1
    ]
  end

  defp json_validator(%Response{} = response) do
    case Jason.decode(response.content) do
      {:ok, decoded} ->
        {:ok, decoded}

      {:error, _error} ->
        {:error,
         Error.invalid_response("Invalid JSON", %{
           "contract_failure" => "invalid_json"
         })}
    end
  end

  defp request_fixture do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
      metadata: %{
        "workflow_phase" => "planner",
        "input_hash" => :crypto.hash(:sha256, "prompt"),
        "input_message_count" => 2,
        "response_format" => PlannerDecision.response_format(),
        "structured_outputs" => true
      }
    })
  end
end
