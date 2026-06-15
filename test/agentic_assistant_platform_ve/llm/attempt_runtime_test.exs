defmodule AgenticAssistantPlatformVe.LLM.AttemptRuntimeTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response

  test "executes one planned attempt with the fake provider" do
    request = request_fixture()

    assert {:ok, %Result{} = result} =
             AttemptRuntime.complete_once(request, provider: :fake, model: "fake:test")

    assert result.status == :succeeded
    assert AttemptRuntime.succeeded?(result)
    refute AttemptRuntime.failed?(result)
    assert %Response{} = result.response
    assert result.response.provider == "fake"
    assert result.response.model == "fake:test"
    assert result.normalized == result.response
    assert result.plan.provider == "fake"
    assert result.plan.model == "fake:test"
    assert result.plan.execution_mode == :direct
    assert result.metadata["attempt_plan_version"] == 1
    assert result.metadata["status"] == "succeeded"
    assert result.metadata["selected_provider"] == "fake"

    assert Repo.aggregate(Attempt, :count) == 0
    refute inspect(result.metadata) =~ "Hola"
    refute inspect(result.metadata) =~ "Sistema"
  end

  test "normalizes provider errors into provider_error results" do
    request = request_fixture()

    assert {:error, %Result{} = result} =
             AttemptRuntime.complete_once(request,
               provider: :fake,
               model: "fake:test",
               simulate_error: :timeout
             )

    assert result.status == :provider_error
    assert AttemptRuntime.failed?(result)
    assert %Error{type: :timeout, retryable: true} = result.error
    assert result.classification.failure == "timeout"
    assert result.classification.retryable == true
    assert result.classification.route_fallback == true
    assert result.metadata["error_type"] == "timeout"
    assert result.metadata["failure_category"] == "receive_timeout"
    assert result.metadata["route_fallback"] == true
  end

  test "normalizes missing provider configuration into terminal no-route result" do
    request = request_fixture()

    assert {:error, %Result{} = result} =
             AttemptRuntime.complete_once(request, provider: :missing, model: "fake:test")

    assert result.status == :terminal_no_route
    assert %Error{type: :configuration_error, retryable: false} = result.error
    assert result.plan.provider == "missing"
    assert result.plan.model == "fake:test"
    assert result.classification.terminal == true
    assert result.metadata["status"] == "terminal_no_route"
  end

  test "applies route catalog selection when route_ids are provided" do
    request = request_fixture()

    assert {:ok, %Result{} = result} =
             AttemptRuntime.complete_once(request,
               provider: :openrouter,
               route_ids: ["openrouter/openai/gpt-oss-120b"],
               provider_module: AgenticAssistantPlatformVe.LLM.Providers.Fake,
               skip_model_catalog_validation: true
             )

    assert result.status == :succeeded
    assert result.plan.route_id == "openrouter/openai/gpt-oss-120b"
    assert result.plan.candidate_route_ids == ["openrouter/openai/gpt-oss-120b"]
    assert result.plan.provider == "openrouter"
    assert result.plan.model == "openai/gpt-oss-120b"
  end

  test "classifies budget and capacity failures separately" do
    request = request_fixture(%{"simulate_error" => "budget_exceeded"})

    assert {:error, %Result{} = result} =
             AttemptRuntime.complete_once(request, provider: :fake, model: "fake:test")

    assert result.status == :budget_or_capacity_error
    assert result.error.type == :budget_exceeded
    assert result.classification.terminal == true
    assert result.metadata["status"] == "budget_or_capacity_error"
  end

  defp request_fixture(metadata \\ %{}) do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
      model: "fake:test",
      max_output_tokens: 240,
      metadata:
        Map.merge(
          %{
            "workflow_phase" => "planner",
            "input_hash" => :crypto.hash(:sha256, "prompt"),
            "input_message_count" => 2
          },
          metadata
        )
    })
  end
end
