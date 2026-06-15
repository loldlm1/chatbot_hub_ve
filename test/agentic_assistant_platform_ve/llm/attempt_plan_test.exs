defmodule AgenticAssistantPlatformVe.LLM.AttemptPlanTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request

  test "builds strict chat plan from current route without raw messages" do
    scope = scope_fixture()
    input_hash = :crypto.hash(:sha256, "planner prompt")

    request =
      Request.new!(scope, %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        max_output_tokens: 300,
        messages: [
          Message.new!(:system, "<system>Bearer hidden-token</system>"),
          Message.new!(:user, "Hola, necesito una recomendacion")
        ],
        metadata: %{
          "workflow_phase" => "planner",
          "workflow_contract" => "planned_assistant",
          "route_id" => "openrouter/openai/gpt-oss-120b",
          "input_hash" => input_hash,
          "input_message_count" => 2,
          "prompt_budget_mode" => "agent_memory_context",
          "response_format" => PlannerDecision.response_format()
        }
      })

    route = %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request}

    assert {:ok, plan} =
             AttemptPlan.from_route(route,
               provider: :openrouter,
               route_ids: [
                 "openrouter/openai/gpt-oss-120b",
                 "openrouter/google/gemini-3.1-flash-lite"
               ],
               route_candidate_id: "openrouter/openai/gpt-oss-120b:primary:1",
               route_candidate_index: 1,
               route_candidate_role: "primary",
               route_candidate_models: ["openai/gpt-oss-120b"],
               structured_outputs: true,
               tools_enabled: true,
               tool_choice: "auto",
               phase_retry_index: 0
             )

    assert plan.provider == "openrouter"
    assert plan.model == "openai/gpt-oss-120b"
    assert plan.route_id == "openrouter/openai/gpt-oss-120b"

    assert plan.candidate_route_ids == [
             "openrouter/openai/gpt-oss-120b",
             "openrouter/google/gemini-3.1-flash-lite"
           ]

    assert plan.execution_mode == :strict_response_format
    assert plan.response_format_sent == true
    assert plan.response_format_strict == true
    assert plan.response_format_schema_name == "assistant_turn_plan"
    assert plan.structured_outputs_sent == true
    assert plan.tools_enabled == true
    assert plan.tools_sent == false
    refute AttemptPlan.tool_call?(plan)
    assert AttemptPlan.strict_response_format?(plan)
    assert plan.input_hash == input_hash
    assert plan.input_message_count == 2

    refute inspect(plan) =~ "Hola, necesito"
    refute inspect(plan) =~ "hidden-token"
    refute inspect(plan) =~ "Bearer"
  end

  test "builds tool-call plan without response-format strict mode" do
    scope = scope_fixture()

    request =
      Request.new!(scope, %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Busca productos")],
        metadata: %{
          "workflow_phase" => "tool_orchestrator",
          "route_id" => "openrouter/openai/gpt-oss-120b",
          "input_message_count" => 1
        }
      })

    route = %{provider_name: :openrouter, model: "openai/gpt-oss-120b", request: request}

    assert {:ok, plan} =
             AttemptPlan.from_route(route,
               tools_enabled: true,
               tool_choice: "auto",
               route_candidate_id: "openrouter/openai/gpt-oss-120b:primary:1"
             )

    assert plan.execution_mode == :tool_call
    assert plan.tools_enabled == true
    assert plan.tools_sent == true
    assert plan.tool_choice_sent == true
    assert plan.tool_choice_value == "auto"
    assert plan.response_format_sent == false
    assert plan.response_format_strict == false
    assert plan.structured_outputs_sent == false
    assert AttemptPlan.tool_call?(plan)
  end

  test "builds AgentMemory strict plan from reasoning attempt input" do
    scope = scope_fixture()
    schema_hash = MemoryDerivationContract.schema_hash()
    input_hash = :crypto.hash(:sha256, "memory events")

    request =
      Request.new!(scope, %{
        session_public_id: "chat_sess_public",
        model: "fake:test",
        messages: [Message.new!(:user, "Evento redacted")],
        metadata: %{
          "workflow_phase" => "agent_memory",
          "response_format" => MemoryDerivationContract.response_format(),
          "structured_outputs" => true
        }
      })

    assert {:ok, plan} =
             AttemptPlan.from_agent_memory(
               %{
                 attempt_type: "memory_derivation",
                 schema_name: MemoryDerivationContract.schema_name(),
                 schema_version: MemoryDerivationContract.schema_version(),
                 schema_hash: schema_hash,
                 input_hash: input_hash,
                 metadata: %{
                   "prompt" => "raw prompt should not be stored",
                   "raw_response" => "raw provider body"
                 }
               },
               request,
               provider: :fake,
               model: "fake:test",
               structured_outputs: true,
               response_format: MemoryDerivationContract.response_format()
             )

    assert plan.provider == "fake"
    assert plan.model == "fake:test"
    assert plan.attempt_type == "memory_derivation"
    assert plan.workflow_phase == "agent_memory"
    assert plan.schema_name == MemoryDerivationContract.schema_name()
    assert plan.schema_version == MemoryDerivationContract.schema_version()
    assert plan.schema_hash == schema_hash
    assert plan.input_hash == input_hash
    assert plan.execution_mode == :strict_response_format
    assert plan.response_format_sent == true
    assert plan.response_format_strict == true
    assert plan.structured_outputs_sent == true
    refute inspect(plan) =~ "raw prompt"
    refute inspect(plan) =~ "raw provider body"
  end

  test "rejects incomplete plans" do
    assert {:error, :invalid_attempt_plan} = AttemptPlan.new(model: "fake:test")
    assert {:error, :invalid_attempt_plan} = AttemptPlan.new(provider: :fake)
  end
end
