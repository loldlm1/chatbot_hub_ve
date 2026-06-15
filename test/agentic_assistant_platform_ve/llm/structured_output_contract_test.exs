defmodule AgenticAssistantPlatformVe.LLM.StructuredOutputContractTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputContract

  test "records OpenRouter strict routing policy without raw schema bodies" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{
          "workflow_phase" => "planner",
          "reasoning" => %{effort: "medium"},
          "response_format" => PlannerDecision.response_format()
        }
      })

    metadata =
      StructuredOutputContract.attempt_metadata(
        %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request},
        tools_enabled: true,
        reasoning_policy: "tenant_phase_reasoning",
        reasoning_effort_overrides: %{"planner" => "high"},
        provider_policy: %{require_parameters: true}
      )

    assert metadata["provider_require_parameters"] == true
    assert metadata["tools_sent"] == false
    assert metadata["reasoning_enabled"] == true
    assert metadata["reasoning_effort"] == "high"
    assert metadata["reasoning_exclude"] == true
    assert metadata["reasoning_policy"] == "tenant_phase_reasoning"
    assert metadata["plugins_sent"] == true
    assert metadata["plugin_ids"] == ["response-healing"]
    assert metadata["response_healing_requested"] == true
    refute Map.has_key?(metadata, "schema")
    refute inspect(metadata) =~ "properties"
  end

  test "omits OpenRouter response healing proof for streaming strict requests" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{
          "workflow_phase" => "planner",
          "response_format" => PlannerDecision.response_format()
        }
      })

    metadata =
      StructuredOutputContract.attempt_metadata(
        %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request},
        stream: true,
        plugins: [%{"id" => "response-healing"}, %{"id" => "other-plugin"}]
      )

    assert metadata["stream"] == true
    assert metadata["plugins_sent"] == true
    assert metadata["plugin_ids"] == ["other-plugin"]
    assert metadata["response_healing_requested"] == false
  end

  test "records configured OpenRouter reasoning default when request metadata omits it" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{
          "workflow_phase" => "answer",
          "response_format" => PlannerDecision.response_format()
        }
      })

    metadata =
      StructuredOutputContract.attempt_metadata(
        %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request},
        provider_policy: %{require_parameters: true}
      )

    assert metadata["reasoning_enabled"] == true
    assert metadata["reasoning_effort"] == "low"
    assert metadata["reasoning_exclude"] == true
  end

  test "records explicit OpenRouter response healing opt-out" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{
          "workflow_phase" => "planner",
          "response_format" => PlannerDecision.response_format()
        }
      })

    metadata =
      StructuredOutputContract.attempt_metadata(
        %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request},
        openrouter_response_healing: false
      )

    assert metadata["plugins_sent"] == true
    assert metadata["plugin_ids"] == ["response-healing"]
    assert metadata["response_healing_requested"] == false
  end

  test "normalizes OpenRouter schema for cross-provider strict output compatibility" do
    response_format = PlannerDecision.response_format()
    assert inspect(response_format) =~ "current_intent"
    assert inspect(response_format) =~ "follow_up_reference"
    assert inspect(response_format) =~ "context_layers_used"
    refute inspect(response_format) =~ "memory_patch"

    normalized = StructuredOutputContract.provider_response_format(:openrouter, response_format)

    refute inspect(normalized) =~ "maxItems"
    assert get_in(normalized, ["json_schema", "strict"]) == true
    assert get_in(normalized, ["json_schema", "schema", "additionalProperties"]) == false
    assert get_in(normalized, ["json_schema", "schema", "properties", "turn_action", "enum"])
  end

  test "records disabled OpenRouter reasoning for strict structured-output compatibility" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{
          "workflow_phase" => "planner",
          "reasoning" => %{effort: "medium", exclude: true},
          "response_format" => PlannerDecision.response_format()
        }
      })

    metadata =
      StructuredOutputContract.attempt_metadata(
        %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request},
        reasoning: false,
        reasoning_policy: "disabled_after_openrouter_missing_content",
        provider_policy: %{require_parameters: true}
      )

    assert metadata["provider_require_parameters"] == true
    assert metadata["response_format_sent"] == true
    assert metadata["reasoning_enabled"] == false
    assert metadata["reasoning_policy"] == "disabled_after_openrouter_missing_content"
    refute Map.has_key?(metadata, "reasoning_effort")
    refute Map.has_key?(metadata, "reasoning_exclude")
  end
end
