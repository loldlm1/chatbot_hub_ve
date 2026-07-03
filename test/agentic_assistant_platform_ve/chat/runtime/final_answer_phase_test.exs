defmodule AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhaseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

  test "planned answers retry blank final answer contracts after normalization" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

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
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "Respuesta de reintento con evidencia suficiente."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer",
             "final_answer"
           ]

    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "blank_answer_text"
    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "structured_contract_retry"
    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0

    assert Enum.map(result.attempts, & &1.metadata["phase_call_index"]) == [1, 2, 2]
    assert Enum.map(result.attempts, & &1.metadata["phase_retry_index"]) == [0, 0, 1]
  end

  test "planned answers retry fallback-model final answer contract failures on the primary model" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "ropa formal"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
      refute Keyword.get(opts, :structured_contract_retry)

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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo revisar las opciones relevantes de ropa formal.",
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
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b", "openai/gpt-oss-20b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "Te recomiendo revisar las opciones relevantes de ropa formal."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "missing_required_fields"
    assert Enum.at(result.attempts, 2).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 2).metadata["retry_policy"] ==
             "structured_contract_retry"

    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0
  end

  test "planned answers advance to next tenant route after final answer primary retry fails" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    route_ids = ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"]

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "ropa formal"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :route_ids) == route_ids
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: "not valid json",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content: Jason.encode!(%{"plans" => []}),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 21, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == "openai/gpt-oss-20b"
      assert Keyword.get(opts, :route_ids) == ["openrouter/openai/gpt-oss-20b"]
      assert Keyword.get(opts, :retry_policy) == "ordered_route_fallback"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo revisar las opciones relevantes de ropa formal.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito ropa formal",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 route_ids: route_ids,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "Te recomiendo revisar las opciones relevantes de ropa formal."

    assert Enum.map(result.attempts, & &1.status) == [
             "succeeded",
             "failed",
             "failed",
             "succeeded"
           ]

    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "invalid_json"

    assert Enum.at(result.attempts, 2).metadata["retry_policy"] ==
             "structured_contract_retry"

    assert Enum.at(result.attempts, 3).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 3).metadata["retry_policy"] == "ordered_route_fallback"
    assert Enum.at(result.attempts, 3).metadata["route_id"] == "openrouter/openai/gpt-oss-20b"
  end

  defp planner_content(turn_action, catalog_intent, normalized_query) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => catalog_intent,
      "normalized_query" => normalized_query,
      "answer_text" => ""
    })
  end
end
