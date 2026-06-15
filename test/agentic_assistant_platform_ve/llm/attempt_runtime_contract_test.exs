defmodule AgenticAssistantPlatformVe.LLM.AttemptRuntimeContractTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response

  test "returns normalized validator output on contract success" do
    request = request_fixture()

    assert {:ok, %Result{} = result} =
             AttemptRuntime.complete_once(
               request,
               [provider: :fake, model: "fake:test"],
               validator: fn %Response{} = response ->
                 {:ok, %{answer_length: String.length(response.content)}}
               end
             )

    assert result.status == :succeeded
    assert %{answer_length: length} = result.normalized
    assert length > 0
    assert result.response.provider == "fake"
  end

  test "normalizes validator LLM errors into contract-error results" do
    request = strict_request_fixture()

    assert {:error, %Result{} = result} =
             AttemptRuntime.complete_once(
               request,
               [
                 provider: :fake,
                 model: "fake:test",
                 structured_outputs: true,
                 response_format: PlannerDecision.response_format()
               ],
               validator: fn %Response{} ->
                 {:error,
                  Error.invalid_response("Planner output failed contract", %{
                    "contract_failure" => "invalid_json"
                  })}
               end
             )

    assert result.status == :contract_error
    assert result.response.provider == "fake"
    assert result.error.type == :invalid_response
    assert result.classification.failure == "invalid_json"
    assert result.classification.category == "invalid_structured_output"
    assert result.classification.retryable == true
    assert result.metadata["status"] == "contract_error"
    assert result.metadata["failure_category"] == "invalid_structured_output"
    assert result.metadata["response_format_sent"] == true
    assert result.metadata["structured_output_strict"] == true
    assert result.metadata["structured_outputs_sent"] == true
  end

  test "normalizes non-LLM validator failures through the contract classifier" do
    request = strict_request_fixture()

    assert {:error, %Result{} = result} =
             AttemptRuntime.complete_once(
               request,
               [
                 provider: :fake,
                 model: "fake:test",
                 structured_outputs: true,
                 response_format: PlannerDecision.response_format()
               ],
               validator: fn %Response{} ->
                 {:error, {:invalid_shape, "answer_text missing", "raw body hidden"}}
               end
             )

    assert result.status == :contract_error
    assert result.error.metadata["contract_failure"] == "invalid_shape"
    assert result.classification.category == "invalid_structured_shape"
    refute inspect(result.metadata) =~ "raw body hidden"
  end

  test "tool attempts can skip strict response-format validation" do
    request =
      request_fixture(%{
        "workflow_phase" => "tool_orchestrator"
      })

    assert {:ok, %Result{} = result} =
             AttemptRuntime.complete_once(request,
               provider: :fake,
               model: "fake:test",
               tools_enabled: true,
               tool_choice: "auto"
             )

    assert result.status == :succeeded
    assert result.plan.execution_mode == :tool_call
    assert result.metadata["tools_sent"] == true
    assert result.metadata["tool_choice_sent"] == true
    assert result.metadata["response_format_sent"] == false
    assert result.metadata["structured_output_strict"] == false
  end

  defp strict_request_fixture do
    request_fixture(%{
      "workflow_phase" => "planner",
      "response_format" => PlannerDecision.response_format(),
      "structured_outputs" => true
    })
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
            "input_hash" => :crypto.hash(:sha256, "prompt"),
            "input_message_count" => 2
          },
          metadata
        )
    })
  end
end
