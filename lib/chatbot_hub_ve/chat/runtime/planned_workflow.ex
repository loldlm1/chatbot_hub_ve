defmodule ChatbotHubVe.Chat.Runtime.PlannedWorkflow do
  @moduledoc """
  Planned-answer workflow coordinator.

  This module composes planner, deterministic evidence, and final-answer phases
  behind a single runtime entrypoint while `ChatbotHubVe.Chat` remains the
  public context facade.
  """

  alias ChatbotHubVe.Chat.PlannerDecision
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
      complete_from_native_planner(opts, planner_state, planner_messages, current_summary)
    end
  end

  defp complete_from_native_planner(
         %{} = opts,
         %{decision: decision} = planner_state,
         planner_messages,
         current_summary
       ) do
    case PlannerDecision.turn_action(decision) do
      "answer_now" ->
        if simple_native_answer?(decision) do
          complete_native_fast_path(opts, planner_state)
        else
          complete_from_native_tools(opts, empty_tool_state(planner_state, opts))
        end

      "needs_clarification" ->
        complete_native_fast_path(opts, planner_state)

      "needs_final_answer" ->
        complete_from_native_tools(opts, empty_tool_state(planner_state, opts))

      "tool_assessment" ->
        run_native_tool_round(opts, planner_state, planner_messages, current_summary, 1)
    end
  end

  defp complete_after_tools(%{} = opts, tool_state, after_planner_state) do
    tool_state =
      tool_state
      |> Map.put(:attempts, after_planner_state.attempts)
      |> Map.put(:planner_decision, after_planner_state.decision)

    case PlannerDecision.turn_action(after_planner_state.decision) do
      "answer_now" ->
        if simple_native_answer?(after_planner_state.decision) do
          complete_native_fast_path(opts, after_planner_state)
        else
          complete_from_native_tools(opts, tool_state)
        end

      "needs_clarification" ->
        complete_native_fast_path(opts, after_planner_state)

      "needs_final_answer" ->
        complete_from_native_tools(opts, tool_state)

      "tool_assessment" ->
        :tool_assessment
    end
  end

  defp complete_native_fast_path(%{} = opts, planner_state) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    PlannerPhase.maybe_complete_fast_path(%{
      scope: scope,
      session: session,
      user_message: user_message,
      attrs: attrs,
      workflow_contract: workflow_contract,
      planner_state: planner_state,
      ops: ops
    })
    |> case do
      {:ok, result} -> {:ok, result}
      :continue -> complete_from_native_tools(opts, empty_tool_state(planner_state, opts))
    end
  end

  defp run_native_tool_round(
         %{} = opts,
         planner_state,
         planner_messages,
         current_summary,
         round
       ) do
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
             grounding_context: grounding_context,
             planner_state: planner_state
           ),
         {:ok, %{status: :needs_planner_after_tools, tool_state: tool_state}} <-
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
             prior_attempts: planner_state.attempts,
             tool_round: round,
             ops: ops
           }),
         {:ok, after_prompt} <-
           PromptBuilder.build_planner_after_tools(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
             memory: call!(ops, :get_session_memory).(scope, session),
             prompt_budget: call!(ops, :prompt_budget).(attrs),
             current_summary: current_summary,
             recent_messages: planner_messages,
             planner_state: planner_state,
             tool_state: tool_state
           ),
         {:ok, after_planner_state} <-
           PlannerPhase.run(%{
             scope: scope,
             session: session,
             user_message: user_message,
             planner_prompt: after_prompt,
             attrs: attrs,
             grounding_context: tool_state.grounding_context || grounding_context,
             retrieval_trace: retrieval_trace,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             workflow_phase: "planner_after_tools",
             prior_attempts: tool_state.attempts,
             attempt_number: length(tool_state.attempts) + 1,
             ops: ops
           }) do
      case complete_after_tools(opts, tool_state, after_planner_state) do
        :tool_assessment ->
          run_native_tool_round(
            %{opts | grounding_context: tool_state.grounding_context || grounding_context},
            after_planner_state,
            planner_messages,
            current_summary,
            round + 1
          )

        result ->
          result
      end
    end
  end

  defp empty_tool_state(planner_state, %{} = opts) do
    grounding_context = Map.fetch!(opts, :grounding_context)

    %{
      attempts: planner_state.attempts,
      tool_messages: [],
      grounding_context: grounding_context,
      tools_evidence: nil,
      tool_results: [],
      tool_names: [],
      tool_loop_conclusion: nil,
      tool_loop_assessment: %{},
      tool_chain_summary: %{},
      planner_decision: planner_state.decision,
      tool_rounds: 0,
      candidate_count: length((grounding_context && grounding_context.citations) || [])
    }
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
          decision: final_planner_decision(tool_state)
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

  defp final_planner_decision(%{
         planner_decision: %{recommended_final_effort: _effort} = decision
       }),
       do: decision

  defp final_planner_decision(tool_state),
    do: %{recommended_final_effort: native_final_effort(tool_state)}

  defp simple_native_answer?(decision) when is_map(decision) do
    catalog_intent =
      Map.get(decision, :catalog_intent) || Map.get(decision, "catalog_intent") || "none"

    needs_tools = Map.get(decision, :needs_tools) || Map.get(decision, "needs_tools") || false

    normalized_query =
      Map.get(decision, :normalized_query) || Map.get(decision, "normalized_query")

    PlannerDecision.turn_action(decision) == "answer_now" and
      catalog_intent == "none" and
      needs_tools != true and
      blank?(normalized_query)
  end

  defp simple_native_answer?(_decision), do: false

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(nil), do: true
  defp blank?(_value), do: false

  defp native_final_effort(%{tools_evidence: %{"evidence_status" => "sufficient"}}), do: "medium"
  defp native_final_effort(_tool_state), do: "high"

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
