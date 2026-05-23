defmodule ChatbotHubVe.Chat.Runtime.EvidencePhase do
  @moduledoc """
  Deterministic server-side evidence phase for planned answers.

  This module owns the decision to run or skip tool evidence, evidence
  construction, and workflow-step metadata for the planned workflow.
  """

  alias ChatbotHubVe.Chat.EvidenceBuilder
  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.LLM.Error, as: LLMError

  def run(%{} = opts) do
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    decision = planner_state.decision

    if Workflow.tool_phase?(workflow_contract) and decision.needs_tools do
      run_required(opts)
    else
      skip(opts)
    end
  end

  defp skip(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    ops = Map.fetch!(opts, :ops)

    step =
      if Workflow.tool_phase?(workflow_contract) do
        call!(ops, :start_workflow_step).(scope, attrs, "tool", %{
          "workflow_contract" => workflow_contract
        })
      end

    call!(ops, :complete_workflow_step).(scope, step, "skipped", nil, %{
      "reason" => "planner_not_required"
    })

    {:ok,
     %{
       attempts: planner_state.attempts,
       tool_messages: [],
       grounding_context: grounding_context,
       tools_evidence: nil,
       tool_results: [],
       tool_names: [],
       candidate_count: length((grounding_context && grounding_context.citations) || [])
     }}
  end

  defp run_required(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    ops = Map.fetch!(opts, :ops)

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "tool", %{
        "workflow_contract" => workflow_contract
      })

    _progress = call!(ops, :maybe_notify_tool_progress).(llm_opts)

    case EvidenceBuilder.build(
           scope,
           grounding_context,
           planner_state.decision,
           call!(ops, :tool_execution_opts).(scope, attrs, llm_opts)
         ) do
      {:ok, tool_result} ->
        call!(ops, :complete_workflow_step).(scope, step, "succeeded", nil, %{
          "tool_names" => tool_result.tool_names,
          "tool_result_count" => tool_result.tool_result_count,
          "failed_tool_count" => tool_result.failed_tool_count,
          "candidate_count" => tool_result.candidate_count,
          "tool_plan" => PlannerDecision.safe_metadata(planner_state.decision)["tool_plan"],
          "tool_results" => tool_result.tool_results,
          "tools_evidence" => tool_result.tools_evidence
        })

        {:ok,
         %{
           attempts: planner_state.attempts,
           tool_messages: [],
           grounding_context: tool_result.grounding_context || grounding_context,
           tools_evidence: tool_result.tools_evidence,
           tool_results: tool_result.tool_results,
           tool_names: tool_result.tool_names,
           candidate_count: tool_result.candidate_count
         }}

      {:error, %LLMError{} = error} ->
        call!(ops, :fail_workflow_step).(scope, step, error, nil)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: planner_state.attempts,
           reason: error
         }}
    end
  end

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
