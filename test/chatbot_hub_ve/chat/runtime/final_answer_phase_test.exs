defmodule ChatbotHubVe.Chat.Runtime.FinalAnswerPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "planned answers retry blank final answer contracts after normalization" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "recomendacion",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "relevance",
             "required_evidence" => [],
             "recommended_final_effort" => "medium",
             "answer_kind" => "grounded"
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "blank_structured_answer_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta de reintento con evidencia suficiente.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 21, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito una recomendacion",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted ==
             "Respuesta de reintento con evidencia suficiente."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "answer",
             "answer"
           ]

    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "blank_answer_text"
    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "blank_structured_answer_retry"
  end
end
