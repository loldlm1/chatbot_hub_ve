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
    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0
  end

  test "planned answers retry OpenRouter fallback-model final answer contract failures on the primary model" do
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
             "normalized_query" => "ropa formal",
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
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
      refute Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "plans" => [
               %{
                 "step_type" => "search",
                 "index_name" => "catalog",
                 "query" => "ropa formal",
                 "limit" => 5
               }
             ]
           }),
         provider: "openrouter",
         model: "openai/gpt-oss-20b",
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "openrouter_primary_model_contract_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo revisar las opciones disponibles de ropa formal.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 21, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito ropa formal",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b", "openai/gpt-oss-20b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted ==
             "Te recomiendo revisar las opciones disponibles de ropa formal."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "missing_required_fields"
    assert Enum.at(result.attempts, 2).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 2).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"

    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0
  end
end
