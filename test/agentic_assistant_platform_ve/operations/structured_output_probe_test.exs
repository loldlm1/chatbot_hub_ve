defmodule AgenticAssistantPlatformVe.Operations.StructuredOutputProbeTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Operations.StructuredOutputProbe

  defmodule FakeProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{} = request, _opts) do
      content =
        case get_in(request.metadata, ["response_format", "json_schema", "name"]) do
          "assistant_turn_plan" ->
            Jason.encode!(%{
              "turn_action" => "answer_now",
              "catalog_intent" => "none",
              "normalized_query" => "",
              "current_intent" => "",
              "follow_up_reference" => "",
              "context_layers_used" => [],
              "answer_text" => "Hola, estoy para ayudarte.",
              "tool_objective" => "",
              "evidence_gap" => "none",
              "planner_stage_echo" => "initial_plan",
              "tool_activity_text" => "",
              "evidence_judgement" => "not_applicable",
              "query_revision" => %{"reason" => "none", "revised_query" => ""},
              "evidence_fit_reason" => ""
            })

          "assistant_answer" ->
            Jason.encode!(%{
              "answer_text" => "Puedo ayudarte con una recomendacion si me dices que buscas.",
              "card_mode" => "none",
              "selected_products" => []
            })
        end

      {:ok,
       %Response{
         content: content,
         provider: "fake",
         model: request.model,
         latency_ms: 9,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8}),
         metadata: %{
           "finish_reason" => "stop",
           "provider_correlation" => %{"http_status" => 200}
         }
       }}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  defmodule BadJsonProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(%Request{} = request, _opts) do
      {:ok,
       %Response{
         content: ~s({"completion_mode":"answer_now"),
         provider: "fake",
         model: request.model,
         latency_ms: 13,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 17}),
         metadata: %{
           "finish_reason" => "length",
           "provider_correlation" => %{"http_status" => 200}
         }
       }}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  test "runs a safe planner probe report without raw response content" do
    assert {:ok, report} =
             StructuredOutputProbe.run(
               provider: :openrouter,
               schema: :planner,
               provider_module: FakeProvider
             )

    assert report.status == "passed"
    assert report.schema == "planner"
    assert report.schema_name == "assistant_turn_plan"
    assert report.strict == true
    assert report.response_format_sent == true
    assert report.tools_sent == false
    assert report.input_tokens == 12
    assert report.output_tokens == 8
    assert report.finish_reason == "stop"
    assert report.provider_http_status == 200
    assert byte_size(report.response_sha256) == 64
    refute inspect(report) =~ "Hola, estoy para ayudarte"
  end

  test "runs a safe final-answer probe report" do
    assert {:ok, report} =
             StructuredOutputProbe.run(
               provider: :openrouter,
               schema: :final_answer,
               model: "openai/gpt-oss-120b",
               provider_module: FakeProvider
             )

    assert report.status == "passed"
    assert report.schema == "final_answer"
    assert report.schema_name == "assistant_answer"
    assert report.provider_require_parameters == true
    assert report.reasoning_enabled == true
    assert report.reasoning_effort == "medium"
    assert report.reasoning_exclude == true
  end

  test "preserves response shape metadata when strict JSON parsing fails" do
    assert {:ok, report} =
             StructuredOutputProbe.run(
               provider: :openrouter,
               schema: :planner,
               provider_module: BadJsonProvider
             )

    assert report.status == "failed"
    assert report.error_type == "invalid_response"
    assert report.failure_category == "invalid_structured_output"
    assert report.contract_failure == "invalid_json"
    assert report.finish_reason == "length"
    assert report.provider_http_status == 200
    assert report.input_tokens == 22
    assert report.output_tokens == 17
    refute inspect(report) =~ "completion_mode"
  end
end
