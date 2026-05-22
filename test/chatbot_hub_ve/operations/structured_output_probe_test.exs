defmodule ChatbotHubVe.Operations.StructuredOutputProbeTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage
  alias ChatbotHubVe.Operations.StructuredOutputProbe

  defmodule FakeProvider do
    @behaviour ChatbotHubVe.LLM.Provider

    @impl true
    def complete(%Request{} = request, _opts) do
      content =
        case get_in(request.metadata, ["response_format", "json_schema", "name"]) do
          "assistant_turn_plan" ->
            Jason.encode!(%{
              "completion_mode" => "answer_now",
              "catalog_intent" => "none",
              "normalized_query" => "",
              "needs_tools" => false,
              "tool_plan" => [],
              "needs_clarification" => false,
              "clarification_question" => "",
              "simple_answer_text" => "Hola, estoy para ayudarte.",
              "price_filter" => %{
                "operator" => "none",
                "amount" => "",
                "amount_max" => "",
                "currency" => "",
                "currency_source" => "none"
              },
              "ranking_strategy" => "relevance",
              "required_evidence" => [],
              "recommended_final_effort" => "medium"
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
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  test "runs a safe planner probe report without raw response content" do
    assert {:ok, report} =
             StructuredOutputProbe.run(
               provider: :cerebras,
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
    assert report.reasoning_enabled == false
  end
end
