defmodule AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhaseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhase
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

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
               workflow_contract: "planned_tool_answer",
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
                       "workflow_contract" => "planned_tool_answer"
                     }}

    assert_received {:assistant_metadata, "mock", "fake:test"}
    assert_received {:append_assistant, ^answer_text, [metadata: %{"provider" => "mock"}]}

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

  test "planned answers retry fallback-model planner contract failures on the primary model" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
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
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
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

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "invalid_shape"
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "structured_contract_retry"
  end

  test "planned answers retry primary-model planner contract failures once" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: "I should return JSON but did not.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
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
             "structured_contract_retry"
  end

  test "planned answers retry planner fast paths with unsupported grounded claims" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           planner_content(
             "answer_now",
             "Tenemos zapatos deportivos disponibles para entrega."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]

    failed_attempt = Enum.at(result.attempts, 0)
    assert failed_attempt.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert failed_attempt.metadata["planner_fast_path"] == true
    assert failed_attempt.metadata["answer_source"] == "planner_simple_answer"
    assert failed_attempt.metadata["unsupported_claim_categories"] == ["availability", "delivery"]
    assert failed_attempt.metadata["response_retry_decision"] == "route_retry"
    refute failed_attempt.metadata["retry_policy"] == "ordered_route_fallback"
    refute inspect(failed_attempt.metadata) =~ "zapatos"
    refute inspect(failed_attempt.metadata) =~ "entrega"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "structured_contract_retry"
  end

  test "planner fast-path purchase and store-policy claims route to final-answer LLM" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           planner_content(
             "answer_now",
             "Puedes comprarlo ahora y la politica de la tienda permite reservarlo."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No puedo completar esa accion desde el runtime actual. Puedo ayudarte a revisar opciones del catalogo.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Agregalo al carrito",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "No puedo completar esa accion"
    assert length(result.attempts) == 2
    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded"]

    planner_attempt = Enum.at(result.attempts, 0)
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert planner_attempt.metadata["turn_action"] == "capability_gap"
    assert planner_attempt.metadata["capability_gap_category"] == "mutable_commerce"
    assert planner_attempt.metadata["capability_gap_recovered"] == true

    assert planner_attempt.metadata["capability_gap_recovery_reason"] ==
             "planner_fast_path_current_runtime_boundary"

    assert planner_attempt.metadata["fast_path_boundary_categories"] == [
             "purchasability",
             "store_policy"
           ]

    assert planner_attempt.metadata["fast_path_boundary_claim_kinds"] == [
             "purchase_action_invitation",
             "store_policy_claim"
           ]

    final_attempt = Enum.at(result.attempts, 1)
    assert final_attempt.metadata["workflow_phase"] == "final_answer"

    all_metadata = inspect(Enum.map(result.attempts, & &1.metadata))
    refute all_metadata =~ "comprarlo"
    refute all_metadata =~ "reservarlo"
    refute all_metadata =~ "Agregalo"
  end

  test "planned answers advance to next tenant route after planner primary retry fails" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    route_ids = ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"]

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :route_ids) == route_ids
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: "not valid json",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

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
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-20b"
      assert Keyword.get(opts, :route_ids) == ["openrouter/openai/gpt-oss-20b"]
      assert Keyword.get(opts, :retry_policy) == "ordered_route_fallback"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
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

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "failed", "succeeded"]
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "invalid_json"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "structured_contract_retry"

    assert Enum.at(result.attempts, 2).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "ordered_route_fallback"
    assert Enum.at(result.attempts, 2).metadata["route_id"] == "openrouter/openai/gpt-oss-20b"
  end

  test "planned answers retry OpenRouter planner query-required contract failures once" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             catalog_intent: "product_comparison",
             normalized_query: ""
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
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
             "structured_contract_retry"
  end

  test "planned answers retry malformed OpenRouter planner contracts once" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "turn_action" => "needs_clarification",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => ""
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, claro. Estoy aqui para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted == "Hola, claro. Estoy aqui para ayudarte."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]
    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "invalid_shape"

    assert Enum.at(result.attempts, 1).metadata["retry_policy"] ==
             "structured_contract_retry"
  end

  defp planner_content(turn_action, answer_text, opts \\ []) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => Keyword.get(opts, :catalog_intent, "none"),
      "normalized_query" => Keyword.get(opts, :normalized_query, ""),
      "answer_text" => answer_text,
      "tool_objective" =>
        Keyword.get(opts, :tool_objective, default_tool_objective(turn_action, opts)),
      "evidence_gap" => Keyword.get(opts, :evidence_gap, default_evidence_gap(turn_action))
    })
  end

  defp default_tool_objective("tool_assessment", opts),
    do: Keyword.get(opts, :normalized_query, "")

  defp default_tool_objective(_turn_action, _opts), do: ""

  defp default_evidence_gap("tool_assessment"), do: "catalog_needed"
  defp default_evidence_gap(_turn_action), do: "none"
end
