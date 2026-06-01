defmodule ChatbotHubVe.Chat.Runtime.PlannedWorkflowTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.WorkflowStateSnapshots
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "characterizes current after-tools planner cap gap before terminal-decision reducer" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Busca un limpiador para poceta",
               client_turn_id: "planned_cap_gap_123",
               enqueue?: false
             )

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "limpiador para poceta manchas negras"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content: "La evidencia recuperada no alcanza; el planner debe decidir sin mas rondas.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 3

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "\"tool_round_limit_reached\":true"

      assert workflow_state.content =~
               "\"allowed_next_actions\":[\"final_answer\",\"needs_clarification\"]"

      assert workflow_state.content =~ "\"planner_stage\":\"evidence_review\""

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "limpiador sanitario antisarro para poceta manchas negras"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 6})
       }}
    end)

    assert {:error, %{turn: failed_turn, reason: reason}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(max_native_tool_rounds: 1, llm_response_retry_budget: 0)
             )

    assert failed_turn.status == "failed"
    assert failed_turn.public_status == "failed"
    assert reason.metadata["contract_failure"] == "planner_stage_action_forbidden"
    assert reason.metadata["planner_stage"] == "evidence_review"

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner"
           ]

    assert List.last(attempts).status == "failed"
    assert List.last(attempts).metadata["contract_failure"] == "planner_stage_action_forbidden"

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, failed_turn), & &1.phase) == [
             "planner",
             "tool_orchestrator"
           ]
  end

  test "manual retry resumes a failed final-answer phase from the planner snapshot" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion",
               client_turn_id: "planned_resume_final_123",
               enqueue?: false
             )

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 3})
       }}
    end)

    assert {:error, %{turn: failed_turn}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert failed_turn.status == "failed"

    assert [planner_snapshot] = WorkflowStateSnapshots.list_for_turn(scope, failed_turn)
    assert planner_snapshot.phase == "planner"

    assert [planner_attempt, failed_final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert failed_final_attempt.metadata["workflow_phase"] == "final_answer"

    assert failed_final_attempt.metadata["workflow_state_resume_snapshot_id"] ==
             planner_snapshot.id

    assert failed_final_attempt.metadata["workflow_state_resume_snapshot_phase"] == "planner"
    assert failed_final_attempt.metadata["workflow_state_resume_phase_index"] == 1

    assert {:ok, retried_turn} =
             Chat.retry_widget_turn(scope, session.public_id, failed_turn.public_id)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta recuperada sin repetir el planner.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 19, output_tokens: 7})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, retried_turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"

    assert [_user_message, assistant_message] = Chat.list_recent_messages(scope, session)
    assert assistant_message.content_redacted == "Respuesta recuperada sin repetir el planner."

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer",
             "final_answer"
           ]

    assert Enum.map(attempts, & &1.attempt_number) == [1, 2, 3]
    assert Enum.map(attempts, & &1.metadata["phase_call_index"]) == [1, 2, 2]

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, completed_turn), & &1.phase) == [
             "planner",
             "final_answer"
           ]
  end

  defp native_llm_opts(extra) do
    [
      provider: :openrouter,
      provider_module: ChatbotHubVe.LLM.MockProvider,
      model: "openai/gpt-oss-120b",
      native_tool_orchestration: true,
      max_native_tool_rounds: 3,
      skip_budget: true,
      provider_pacing: false
    ]
    |> Keyword.merge(extra)
  end

  defp planner_content(turn_action, catalog_intent, normalized_query) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => catalog_intent,
      "normalized_query" => normalized_query,
      "answer_text" => "",
      "tool_objective" => tool_objective(turn_action, normalized_query),
      "evidence_gap" => "none",
      "memory_patch" => %{}
    })
  end

  defp tool_objective("tool_assessment", normalized_query), do: normalized_query
  defp tool_objective(_turn_action, _normalized_query), do: ""
end
