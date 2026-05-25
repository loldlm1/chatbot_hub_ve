defmodule ChatbotHubVe.Chat.Runtime.PlannedWorkflow do
  @moduledoc """
  Planned-answer workflow coordinator.

  This module composes planner, deterministic evidence, and final-answer phases
  behind a single runtime entrypoint while `ChatbotHubVe.Chat` remains the
  public context facade.
  """

  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.Runtime.EvidencePhase
  alias ChatbotHubVe.Chat.Runtime.FinalAnswerPhase
  alias ChatbotHubVe.Chat.Runtime.NativeToolOrchestratorPhase
  alias ChatbotHubVe.Chat.Runtime.PlannerPhase
  alias ChatbotHubVe.LLM.Error, as: LLMError

  def run(%{} = opts) do
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)

    with {:ok, session, planner_messages, current_summary} <-
           prepare_planner_context(opts) do
      opts = %{
        opts
        | session: session,
          grounding_context: grounding_context,
          retrieval_trace: retrieval_trace
      }

      if native_tool_orchestration?(llm_opts) do
        run_native_tool_workflow(opts, planner_messages, current_summary)
      else
        run_structured_planner_workflow(opts, planner_messages, current_summary)
      end
    else
      {:error, %{session: _session, user_message: _message} = error} ->
        {:error, error}

      {:error, %LLMError{} = error} ->
        workflow_error(session, user_message, [], error)

      {:error, reason} ->
        workflow_error(session, user_message, [], reason)
    end
  end

  defp run_structured_planner_workflow(%{} = opts, planner_messages, current_summary) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    with {:ok, planner_prompt} <-
           PromptBuilder.build_planner(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
             memory: call!(ops, :get_session_memory).(scope, session),
             prompt_budget: call!(ops, :prompt_budget).(attrs),
             current_summary: current_summary,
             recent_messages: planner_messages
           ),
         {:ok, planner_state} <-
           PlannerPhase.run(%{
             scope: scope,
             session: session,
             user_message: user_message,
             planner_prompt: planner_prompt,
             attrs: attrs,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             ops: ops
           }) do
      complete_from_planner(opts, planner_state)
    end
  end

  defp run_native_tool_workflow(%{} = opts, planner_messages, current_summary) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    with {:ok, tool_prompt} <-
           PromptBuilder.build_tool_orchestrator(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
             memory: call!(ops, :get_session_memory).(scope, session),
             prompt_budget: call!(ops, :prompt_budget).(attrs),
             current_summary: current_summary,
             recent_messages: planner_messages,
             grounding_context: grounding_context
           ),
         {:ok, %{status: :needs_final, tool_state: tool_state}} <-
           NativeToolOrchestratorPhase.run(%{
             scope: scope,
             session: session,
             user_message: user_message,
             tool_prompt: tool_prompt,
             attrs: attrs,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             ops: ops
           }) do
      complete_from_native_tools(opts, tool_state)
    else
      {:ok, %{status: :completed, result: result}} ->
        {:ok, result}

      {:error, error} ->
        {:error, error}
    end
  end

  defp complete_from_native_tools(%{} = opts, tool_state) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    answer_grounding_context = tool_state.grounding_context

    attrs =
      attrs
      |> put_attr(:tools_evidence, tool_state.tools_evidence)
      |> put_attr(:tool_chain_summary, tool_state.tool_chain_summary)
      |> put_attr(:tool_loop_conclusion, tool_state.tool_loop_conclusion)
      |> put_attr(:tool_loop_assessment, Map.get(tool_state, :tool_loop_assessment))

    with {:ok, answer_prompt} <-
           call!(ops, :build_final_prompt).(
             scope,
             session,
             answer_grounding_context,
             attrs,
             user_message
           ) do
      FinalAnswerPhase.run(%{
        scope: scope,
        session: session,
        user_message: user_message,
        final_prompt: answer_prompt,
        attrs: attrs,
        grounding_context: answer_grounding_context,
        retrieval_trace: retrieval_trace,
        llm_opts: llm_opts,
        workflow_contract: workflow_contract,
        planner_state: %{
          native_tool_orchestration: true,
          decision: %{recommended_final_effort: native_final_effort(tool_state)}
        },
        tool_state: tool_state,
        ops: ops
      })
    end
  end

  defp complete_from_planner(%{} = opts, planner_state) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    case PlannerPhase.maybe_complete_fast_path(%{
           scope: scope,
           session: session,
           user_message: user_message,
           attrs: attrs,
           workflow_contract: workflow_contract,
           planner_state: planner_state,
           ops: ops
         }) do
      {:ok, result} ->
        {:ok, result}

      :continue ->
        with {:ok, tool_state} <-
               EvidencePhase.run(%{
                 scope: scope,
                 session: session,
                 user_message: user_message,
                 attrs: attrs,
                 grounding_context: grounding_context,
                 retrieval_trace: retrieval_trace,
                 llm_opts: llm_opts,
                 workflow_contract: workflow_contract,
                 planner_state: planner_state,
                 ops: ops
               }),
             answer_grounding_context <- tool_state.grounding_context || grounding_context,
             attrs <- put_attr(attrs, :tools_evidence, tool_state.tools_evidence),
             {:ok, answer_prompt} <-
               call!(ops, :build_final_prompt).(
                 scope,
                 session,
                 answer_grounding_context,
                 attrs,
                 user_message
               ) do
          FinalAnswerPhase.run(%{
            scope: scope,
            session: session,
            user_message: user_message,
            final_prompt: answer_prompt,
            attrs: attrs,
            grounding_context: answer_grounding_context,
            retrieval_trace: retrieval_trace,
            llm_opts: llm_opts,
            workflow_contract: workflow_contract,
            planner_state: planner_state,
            tool_state: tool_state,
            ops: ops
          })
        end
    end
  end

  defp prepare_planner_context(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    attrs = Map.fetch!(opts, :attrs)
    user_message = Map.fetch!(opts, :user_message)
    ops = Map.fetch!(opts, :ops)

    case call!(ops, :list_recent_messages).(scope, session) do
      messages when is_list(messages) ->
        call!(ops, :prepare_compaction_context).(scope, session, messages, attrs, user_message)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp workflow_error(session, user_message, attempts, %LLMError{} = error) do
    {:error, %{session: session, user_message: user_message, attempts: attempts, reason: error}}
  end

  defp workflow_error(session, user_message, attempts, reason) do
    error =
      LLMError.provider_unavailable("Assistant workflow failed", %{
        reason: inspect(reason)
      })

    workflow_error(session, user_message, attempts, error)
  end

  defp put_attr(attrs, key, value) when is_list(attrs), do: Keyword.put(attrs, key, value)
  defp put_attr(attrs, key, value) when is_map(attrs), do: Map.put(attrs, key, value)
  defp put_attr(_attrs, key, value), do: [{key, value}]

  defp native_tool_orchestration?(llm_opts) do
    Keyword.get(llm_opts, :provider) in [:openrouter, "openrouter"] and
      Keyword.get(llm_opts, :native_tool_orchestration) == true
  end

  defp native_final_effort(%{tools_evidence: %{"evidence_status" => "sufficient"}}), do: "medium"
  defp native_final_effort(_tool_state), do: "high"

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
