defmodule ChatbotHubVe.Chat.Runtime.PlannerPhaseTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.Runtime.PlannerPhase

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
end
