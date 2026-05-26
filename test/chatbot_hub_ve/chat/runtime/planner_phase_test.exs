defmodule ChatbotHubVe.Chat.Runtime.PlannerPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Runtime.PlannerPhase
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "planner fast path stores a planner-only answer through injected runtime operations" do
    test_pid = self()

    ops = %{
      append_assistant_message: fn :scope, :session, content, opts ->
        send(test_pid, {:append_assistant, content, opts})
        {:ok, %{session: :updated_session, message: %{role: "assistant", content: content}}}
      end,
      assistant_metadata: fn response, %{} ->
        send(test_pid, {:assistant_metadata, response.provider, response.model})
        %{"provider" => response.provider, "model" => response.model}
      end,
      complete_workflow_step: fn :scope, :answer_step, "skipped", nil, metadata ->
        send(test_pid, {:complete_step, metadata})
        :ok
      end,
      fail_workflow_step: fn _scope, _step, error, _attempt ->
        send(test_pid, {:unexpected_failure, error})
        :ok
      end,
      maybe_update_session_memory: fn :scope,
                                      :updated_session,
                                      :user_message,
                                      assistant_message,
                                      nil ->
        send(test_pid, {:memory_update, assistant_message})
        []
      end,
      start_workflow_step: fn :scope, %{locale: "es"}, "answer", metadata ->
        send(test_pid, {:start_step, metadata})
        :answer_step
      end
    }

    planner_attempt = %{status: "succeeded", provider: "mock", model: "fake:test"}
    answer_text = "Hola, claro. Estoy aqui para ayudarte."

    assert {:ok, result} =
             PlannerPhase.maybe_complete_fast_path(%{
               scope: :scope,
               session: :session,
               user_message: :user_message,
               attrs: %{locale: "es"},
               workflow_contract: "planned_answer",
               planner_state: %{
                 decision: %{
                   completion_mode: "answer_now",
                   simple_answer_text: answer_text
                 },
                 attempts: [planner_attempt]
               },
               ops: ops
             })

    assert result.session == :updated_session
    assert result.attempt == planner_attempt
    assert result.attempts == [planner_attempt]
    assert result.runtime_warnings == []

    assert_received {:start_step,
                     %{
                       "answer_source" => "planner_simple_answer",
                       "completion_mode" => "answer_now",
                       "workflow_contract" => "planned_answer"
                     }}

    assert_received {:assistant_metadata, "mock", "fake:test"}
    assert_received {:append_assistant, ^answer_text, [metadata: %{"provider" => "mock"}]}
    assert_received {:memory_update, %{role: "assistant", content: ^answer_text}}

    assert_received {:complete_step,
                     %{
                       "answer_source" => "planner_simple_answer",
                       "completion_mode" => "answer_now",
                       "final_effort" => "planner_only",
                       "reason" => "planner_only"
                     }}

    refute_received {:unexpected_failure, _error}
  end

  test "non fast-path planner decisions continue to evidence and final answer phases" do
    assert :continue =
             PlannerPhase.maybe_complete_fast_path(%{
               planner_state: %{
                 decision: %{
                   completion_mode: "needs_evidence",
                   simple_answer_text: ""
                 },
                 attempts: []
               }
             })
  end

  test "planned answers retry OpenRouter fallback-model planner contract failures on the primary model" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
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
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "openrouter_primary_model_contract_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "answer_now",
             "catalog_intent" => "none",
             "normalized_query" => "",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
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
             "answer_kind" => "simple"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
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

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "invalid_shape"
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"
  end

  test "planned answers retry OpenRouter primary-model planner contract failures once" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      refute Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content: "I should return JSON but did not.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "openrouter_primary_model_contract_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "answer_now",
             "catalog_intent" => "none",
             "normalized_query" => "",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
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
             "answer_kind" => "simple"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).model == "openai/gpt-oss-120b"
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "invalid_json"
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"
  end

  test "planned answers retry OpenRouter planner query-required contract failures once" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "turn_action" => "tool_assessment",
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_comparison",
             "normalized_query" => "",
             "needs_tools" => true,
             "tool_plan" => [%{"tool" => "search_products"}],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "N/A",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "cheapest",
             "required_evidence" => ["price", "availability"],
             "recommended_final_effort" => "medium",
             "answer_kind" => "comparison"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 7})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "answer_now",
             "catalog_intent" => "none",
             "normalized_query" => "",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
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
             "answer_kind" => "simple"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "query_required"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"
  end

  test "planned answers retry OpenRouter inconsistent planner contracts once" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "turn_action" => "needs_clarification",
             "completion_mode" => "answer_now",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => true,
             "clarification_question" => "¿Que tipo de producto buscas?",
             "simple_answer_text" => "Te ayudo.",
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
             "answer_kind" => "clarification"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 7})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "answer_now",
             "catalog_intent" => "none",
             "normalized_query" => "",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "Hola, claro. Estoy aqui para ayudarte.",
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
             "answer_kind" => "simple"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "inconsistent_turn_action"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"
  end
end
