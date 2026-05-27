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
  alias ChatbotHubVe.Chat.Runtime.WorkflowState
  alias ChatbotHubVe.Chat.WorkflowStateSnapshots
  alias ChatbotHubVe.LLM.Attempts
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
    workflow_state = initial_workflow_state(opts)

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
      workflow_state = record_planner_workflow_state(opts, workflow_state, planner_state)

      complete_from_native_planner(
        opts,
        planner_state,
        planner_messages,
        current_summary,
        workflow_state
      )
    end
  end

  defp complete_from_native_planner(
         %{} = opts,
         %{decision: decision} = planner_state,
         planner_messages,
         current_summary,
         workflow_state
       ) do
    case PlannerDecision.turn_action(decision) do
      "answer_now" ->
        if simple_native_answer?(decision) do
          complete_native_fast_path(opts, planner_state, workflow_state)
        else
          complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)
        end

      "needs_clarification" ->
        complete_native_fast_path(opts, planner_state, workflow_state)

      "final_answer" ->
        complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)

      "tool_assessment" ->
        run_native_tool_round(
          opts,
          planner_state,
          planner_messages,
          current_summary,
          1,
          workflow_state
        )
    end
  end

  defp complete_after_tools(%{} = opts, tool_state, after_planner_state, workflow_state) do
    tool_state =
      tool_state
      |> Map.put(:attempts, after_planner_state.attempts)
      |> Map.put(:planner_decision, after_planner_state.decision)

    case PlannerDecision.turn_action(after_planner_state.decision) do
      "answer_now" ->
        if simple_native_answer?(after_planner_state.decision) do
          complete_native_fast_path(opts, after_planner_state, workflow_state)
        else
          complete_from_native_tools(opts, tool_state, workflow_state)
        end

      "needs_clarification" ->
        complete_native_fast_path(opts, after_planner_state, workflow_state)

      "final_answer" ->
        complete_from_native_tools(opts, tool_state, workflow_state)

      "tool_assessment" ->
        :tool_assessment
    end
  end

  defp complete_native_fast_path(%{} = opts, planner_state, workflow_state) do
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
      {:ok, result} ->
        {:ok, result}

      :continue ->
        complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)
    end
  end

  defp run_native_tool_round(
         %{} = opts,
         planner_state,
         planner_messages,
         current_summary,
         round,
         workflow_state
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
             planner_state: planner_state,
             workflow_state: workflow_state
           ),
         {:ok, %{status: :needs_planner, tool_state: tool_state}} <-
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
           }) do
      workflow_state = record_tool_workflow_state(opts, workflow_state, tool_state)

      with {:ok, after_prompt} <-
             PromptBuilder.build_planner_with_tool_state(scope, session, user_message,
               assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
               memory: call!(ops, :get_session_memory).(scope, session),
               prompt_budget: call!(ops, :prompt_budget).(attrs),
               current_summary: current_summary,
               recent_messages: planner_messages,
               grounding_context: tool_state.grounding_context || grounding_context,
               planner_state: planner_state,
               tool_state: tool_state,
               workflow_state: workflow_state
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
               workflow_phase: "planner",
               prior_attempts: tool_state.attempts,
               attempt_number: length(tool_state.attempts) + 1,
               ops: ops
             }) do
        workflow_state = record_planner_workflow_state(opts, workflow_state, after_planner_state)

        case complete_after_tools(opts, tool_state, after_planner_state, workflow_state) do
          :tool_assessment ->
            run_native_tool_round(
              %{opts | grounding_context: tool_state.grounding_context || grounding_context},
              after_planner_state,
              planner_messages,
              current_summary,
              round + 1,
              workflow_state
            )

          result ->
            result
        end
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

  defp complete_from_native_tools(%{} = opts, tool_state, workflow_state) do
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
      |> put_attr(:workflow_state, workflow_state)

    with {:ok, answer_prompt} <-
           call!(ops, :build_final_prompt).(
             scope,
             session,
             answer_grounding_context,
             attrs,
             user_message
           ),
         {:ok, result} <-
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
           }) do
      _workflow_state = record_final_workflow_state(opts, workflow_state, result)

      {:ok, result}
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

  defp initial_workflow_state(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    attrs = Map.fetch!(opts, :attrs)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    turn = fetch_attr(attrs, :turn)

    WorkflowState.new(
      workflow_contract: workflow_contract,
      max_native_tool_rounds: option(llm_opts, :max_native_tool_rounds),
      tenant_public_id: scope.tenant_public_id,
      session_public_id: public_id(session),
      turn_public_id: public_id(turn)
    )
  end

  defp record_planner_workflow_state(
         %{} = opts,
         %WorkflowState{} = workflow_state,
         %{decision: decision} = planner_state
       ) do
    attempt = Map.get(planner_state, :attempt)

    workflow_state =
      WorkflowState.record_planner(workflow_state, decision,
        attempt_id: attempt_id(attempt),
        status: "succeeded"
      )

    persist_workflow_snapshot(
      opts,
      workflow_state,
      "planner",
      Map.get(planner_state, :workflow_step),
      attempt
    )

    workflow_state
  end

  defp record_tool_workflow_state(%{} = opts, %WorkflowState{} = workflow_state, tool_state) do
    attempt = Map.get(tool_state, :attempt) || List.last(Map.get(tool_state, :attempts, []))

    workflow_state =
      WorkflowState.record_tool_round(workflow_state, tool_state,
        attempt_id: attempt_id(attempt),
        native_tool_round: Map.get(tool_state, :tool_rounds),
        status: "succeeded"
      )

    persist_workflow_snapshot(
      opts,
      workflow_state,
      "tool_orchestrator",
      Map.get(tool_state, :workflow_step),
      attempt
    )

    workflow_state
  end

  defp record_final_workflow_state(%{} = opts, %WorkflowState{} = workflow_state, result) do
    attempt = Map.get(result, :attempt)

    workflow_state =
      WorkflowState.record_final_answer(workflow_state, final_answer_payload(result),
        attempt_id: attempt_id(attempt),
        answer_source: "final_provider",
        terminal_reason: "answered",
        status: "succeeded"
      )

    persist_workflow_snapshot(
      opts,
      workflow_state,
      "final_answer",
      Map.get(result, :workflow_step),
      attempt
    )

    workflow_state
  end

  defp persist_workflow_snapshot(
         %{} = opts,
         %WorkflowState{} = workflow_state,
         phase,
         step,
         attempt
       ) do
    scope = Map.fetch!(opts, :scope)
    attrs = Map.fetch!(opts, :attrs)
    metadata = WorkflowState.metadata(workflow_state)

    snapshot_id =
      case fetch_attr(attrs, :turn) do
        %{} = turn ->
          snapshot_attrs =
            %{
              phase: phase,
              phase_index: metadata["phase_index"],
              state_version: metadata["state_version"],
              state_hash: metadata["state_hash"],
              workflow_step: step,
              llm_attempt: attempt,
              snapshot: WorkflowState.compact_snapshot(workflow_state),
              metadata: metadata
            }

          case WorkflowStateSnapshots.create(scope, turn, snapshot_attrs) do
            {:ok, snapshot} -> snapshot.id
            {:error, _reason} -> nil
          end

        _other ->
          nil
      end

    update_attempt_workflow_metadata(scope, attempt, metadata, phase, snapshot_id)
  end

  defp update_attempt_workflow_metadata(_scope, nil, _metadata, _phase, _snapshot_id), do: :ok

  defp update_attempt_workflow_metadata(scope, attempt, metadata, phase, snapshot_id) do
    workflow_metadata =
      %{
        "workflow_state_hash" => metadata["state_hash"],
        "workflow_state_phase_index" => metadata["phase_index"],
        "workflow_state_snapshot_phase" => phase
      }
      |> maybe_put("workflow_state_snapshot_id", snapshot_id)

    _ignored = Attempts.merge_metadata(scope, attempt, workflow_metadata)

    :ok
  end

  defp final_answer_payload(result) do
    metadata =
      result
      |> Map.get(:assistant_message)
      |> case do
        %{metadata: metadata} when is_map(metadata) -> metadata
        _other -> %{}
      end

    attempt_metadata =
      result
      |> Map.get(:attempt)
      |> case do
        %{metadata: metadata} when is_map(metadata) -> metadata
        _other -> %{}
      end

    grounding = fetch_attr(metadata, :grounding, %{})
    presentation = fetch_attr(grounding, :presentation, %{})
    attempt_presentation = fetch_attr(attempt_metadata, :recommendation_presentation, %{})

    %{
      "card_mode" => fetch_attr(presentation, :mode, fetch_attr(attempt_presentation, :mode)),
      "selected_products" =>
        fetch_attr(
          grounding,
          :citations,
          fetch_attr(attempt_presentation, :selected_products, [])
        )
    }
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

  defp fetch_attr(attrs, key, default \\ nil)

  defp fetch_attr(attrs, key, default) when is_list(attrs) or is_map(attrs) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp fetch_attr(_attrs, _key, default), do: default

  defp option(opts, key, default \\ nil)
  defp option(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)
  defp option(opts, key, default) when is_map(opts), do: Map.get(opts, key, default)
  defp option(_opts, _key, default), do: default

  defp public_id(%{public_id: public_id}) when is_binary(public_id), do: public_id
  defp public_id(_value), do: nil

  defp attempt_id(%{id: id}) when is_integer(id), do: id
  defp attempt_id(_attempt), do: nil

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp native_tool_orchestration?(llm_opts) do
    Keyword.get(llm_opts, :provider) in [:openrouter, "openrouter"] and
      Keyword.get(llm_opts, :native_tool_orchestration) == true
  end

  defp final_planner_decision(%{planner_decision: %{} = decision}), do: decision
  defp final_planner_decision(_tool_state), do: %{}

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

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
