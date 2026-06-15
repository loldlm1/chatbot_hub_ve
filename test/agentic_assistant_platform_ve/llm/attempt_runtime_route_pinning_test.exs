defmodule AgenticAssistantPlatformVe.LLM.AttemptRuntimeRoutePinningTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.PinnedRoute
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  @primary_route "openrouter/deepseek/deepseek-v4-flash"
  @fallback_route "openrouter/google/gemini-3.1-flash-lite"

  defmodule FallbackOnlyProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{model: "google/gemini-3.1-flash-lite"} = request, _opts) do
      Response.new(%{
        content: Jason.encode!(%{"ok" => true, "model" => request.model}),
        provider: "openrouter",
        model: request.model,
        usage: Usage.new(%{input_tokens: 7, output_tokens: 4}),
        latency_ms: 1
      })
    end

    def complete(_request, _opts), do: {:error, Error.timeout("Provider timed out")}

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  test "winning fallback route can be pinned and reused for terminal work" do
    assert {:ok, run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               base_openrouter_opts(),
               validator: &json_validator/1
             )

    assert {:ok, %PinnedRoute{} = pinned} = AttemptRuntime.pin_winning_route(run)
    assert pinned.provider == "openrouter"
    assert pinned.model == "google/gemini-3.1-flash-lite"
    assert pinned.route_id == @fallback_route
    assert pinned.metadata["status"] == "pinned_route"
    refute inspect(pinned.metadata) =~ "Hola"
    refute inspect(pinned.metadata) =~ "Sistema"

    pinned_opts =
      AttemptRuntime.pinned_route_opts(pinned,
        provider_module: FallbackOnlyProvider,
        response_format: PlannerDecision.response_format(),
        structured_outputs: true
      )

    assert Keyword.fetch!(pinned_opts, :route_id) == @fallback_route
    assert Keyword.fetch!(pinned_opts, :route_ids) == [@fallback_route]
    assert Keyword.fetch!(pinned_opts, :model) == "google/gemini-3.1-flash-lite"
    assert Keyword.fetch!(pinned_opts, :pinned_route) == true

    assert {:ok, result} =
             AttemptRuntime.complete_once(request_fixture(), pinned_opts,
               validator: &json_validator/1
             )

    assert result.status == :succeeded
    assert result.plan.route_id == @fallback_route
    assert result.response.model == "google/gemini-3.1-flash-lite"
  end

  test "non-successful results cannot be pinned" do
    assert {:error, run} =
             AttemptRuntime.complete_with_retries(
               request_fixture(),
               Keyword.put(base_openrouter_opts(), :route_ids, [@primary_route]),
               validator: &json_validator/1
             )

    assert {:error, :no_successful_route} = AttemptRuntime.pin_winning_route(run.result)
  end

  defp base_openrouter_opts do
    [
      provider: :openrouter,
      provider_module: FallbackOnlyProvider,
      route_ids: [@primary_route, @fallback_route],
      response_format: PlannerDecision.response_format(),
      structured_outputs: true,
      llm_response_retry_budget: 0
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
