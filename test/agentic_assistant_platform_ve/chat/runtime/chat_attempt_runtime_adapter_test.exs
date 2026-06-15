defmodule AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapterTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapter
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  defmodule InvalidJsonThenPlannerSuccessProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{} = request, _opts) do
      count = Process.get(:chat_attempt_runtime_adapter_attempt_count, 0) + 1
      Process.put(:chat_attempt_runtime_adapter_attempt_count, count)

      content =
        case count do
          1 -> "not valid json"
          _count -> planner_content()
        end

      {:ok,
       %Response{
         content: content,
         provider: "mock",
         model: request.model,
         latency_ms: 7,
         usage: Usage.new(%{input_tokens: 11, output_tokens: 5})
       }}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}

    defp planner_content do
      Jason.encode!(%{
        "turn_action" => "answer_now",
        "catalog_intent" => "none",
        "normalized_query" => "",
        "answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
        "tool_objective" => "",
        "evidence_gap" => "none"
      })
    end
  end

  test "persists runtime failures and leaves the winning strict attempt started" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")
    request = planner_request(scope, session)

    Process.delete(:chat_attempt_runtime_adapter_attempt_count)

    assert {:ok, response, started_attempt, [failed_attempt]} =
             ChatAttemptRuntimeAdapter.complete_phase(%{
               scope: scope,
               session: session,
               user_message: user_message,
               request: request,
               llm_opts: llm_opts(),
               grounding_context: nil,
               retrieval_trace: nil,
               attempt_number: 1,
               validator: &planner_validator/1
             })

    assert response.content =~ "answer_now"

    assert failed_attempt.status == "failed"
    assert failed_attempt.attempt_number == 1
    assert failed_attempt.error_type == "invalid_response"
    assert failed_attempt.metadata["contract_failure"] == "invalid_json"
    assert failed_attempt.metadata["response_retry_decision"] == "route_retry"
    assert failed_attempt.metadata["execution_mode"] == "strict_response_format"
    refute failed_attempt.metadata["retry_policy"]

    assert started_attempt.status == "started"
    assert started_attempt.attempt_number == 2
    assert started_attempt.metadata["retry_policy"] == "structured_contract_retry"
    assert started_attempt.metadata["phase_retry_index"] == 1
    assert started_attempt.metadata["execution_mode"] == "strict_response_format"

    manifests = ContextManifests.list_for_attempts(scope, [failed_attempt.id, started_attempt.id])
    assert length(manifests) == 2

    safe_manifest_dump = inspect(manifests)
    refute safe_manifest_dump =~ "PRIVATE_PROMPT"
    refute safe_manifest_dump =~ "aapv_wgt_SECRET"
    refute safe_manifest_dump =~ "\"content\""
  after
    Process.delete(:chat_attempt_runtime_adapter_attempt_count)
  end

  defp planner_request(scope, session) do
    Request.new!(scope, %{
      session_public_id: session.public_id,
      model: "mock-planner",
      messages: [LLMMessage.new!(:system, "Sistema"), LLMMessage.new!(:user, "Hola")],
      metadata: %{
        "workflow_phase" => "planner",
        "workflow_contract" => "planned_tool_answer",
        "input_hash" => :crypto.hash(:sha256, "planner prompt"),
        "input_message_count" => 2,
        "response_format" => PlannerDecision.response_format(),
        "structured_outputs" => true,
        "context_manifest" => unsafe_context_manifest()
      }
    })
  end

  defp llm_opts do
    [
      provider: :mock,
      provider_module: InvalidJsonThenPlannerSuccessProvider,
      model: "mock-planner",
      response_format: PlannerDecision.response_format(),
      structured_outputs: true,
      tools_enabled: false,
      llm_response_retry_budget: 1
    ]
  end

  defp planner_validator(%Response{} = response) do
    PlannerDecision.from_response(response,
      planner_stage: "initial_plan",
      allowed_next_actions: ["answer_now"],
      allow_initial_final_answer?: true
    )
  end

  defp unsafe_context_manifest do
    %{
      "layers" => [
        %{
          "name" => "planner_contract",
          "messages" => [
            %{
              "role" => "system",
              "content" => "PRIVATE_PROMPT aapv_wgt_SECRET",
              "token_estimate" => 8
            }
          ]
        }
      ],
      "metadata" => %{"prompt_kind" => "planner"}
    }
  end
end
