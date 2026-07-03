defmodule AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine do
  @moduledoc """
  Planned-answer workflow coordinator.

  This module composes planner, optional native tool orchestration, and
  final-answer phases behind a single runtime entrypoint while
  `AgenticAssistantPlatformVe.Chat` remains the public context facade.
  """

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhase
  alias AgenticAssistantPlatformVe.Chat.Runtime.NativeToolOrchestratorPhase
  alias AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhase
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError

  def run(%{} = opts) do
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)

    with {:ok, session, planner_messages} <-
           prepare_planner_context(opts) do
      opts = %{
        opts
        | session: session,
          grounding_context: grounding_context,
          retrieval_trace: retrieval_trace
      }

      case maybe_resume_retried_final_answer(opts) do
        {:resume, result} -> result
        :full_run -> run_planned_tool_answer_workflow(opts, planner_messages)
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

  defp run_planned_tool_answer_workflow(%{} = opts, planner_messages) do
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
    planner_stage = WorkflowState.initial_planner_stage()

    allowed_next_actions =
      WorkflowState.allowed_next_actions_for_planner_stage(planner_stage, workflow_state)

    notify_workflow_progress(opts, "planning")

    with :ok <- maybe_cancel_workflow(opts, "before_initial_planner"),
         {:ok, planner_prompt} <-
           PromptBuilder.build_planner(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
             prompt_budget: call!(ops, :prompt_budget).(attrs),
             recent_messages: planner_messages,
             workflow_state: workflow_state,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             planner_stage: planner_stage,
             allowed_next_actions: allowed_next_actions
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
             planner_stage: planner_stage,
             allowed_next_actions: allowed_next_actions,
             allow_initial_final_answer?: true,
             ops: ops
           }) do
      workflow_state = record_planner_workflow_state(opts, workflow_state, planner_state)

      complete_from_native_planner(
        opts,
        planner_state,
        planner_messages,
        workflow_state
      )
    end
  end

  defp maybe_resume_retried_final_answer(%{} = opts) do
    attrs = Map.fetch!(opts, :attrs)
    llm_opts = Map.fetch!(opts, :llm_opts)
    turn = fetch_attr(attrs, :turn)

    cond do
      option(llm_opts, :phase_local_retry_resume, true) == false ->
        :full_run

      not retried_turn?(turn) ->
        :full_run

      true ->
        resume_retried_final_answer(opts, turn)
    end
  end

  defp resume_retried_final_answer(%{} = opts, turn) do
    scope = Map.fetch!(opts, :scope)

    case WorkflowStateSnapshots.latest_for_turn(scope, turn) do
      %{snapshot: snapshot} = workflow_snapshot ->
        if final_answer_resume_snapshot?(workflow_snapshot, snapshot) do
          case do_resume_retried_final_answer(opts, workflow_snapshot, snapshot) do
            :full_run -> :full_run
            result -> {:resume, result}
          end
        else
          :full_run
        end

      _other ->
        :full_run
    end
  end

  defp do_resume_retried_final_answer(%{} = opts, workflow_snapshot, snapshot) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)

    prior_attempts =
      scope
      |> Attempts.list_for_session(session)
      |> Enum.filter(&(&1.user_message_id == user_message.id))

    unless final_answer_failed?(prior_attempts) and not final_answer_succeeded?(prior_attempts) do
      :full_run
    else
      resume_final_answer_from_snapshot(opts, workflow_snapshot, snapshot, prior_attempts)
    end
  end

  defp resume_final_answer_from_snapshot(%{} = opts, workflow_snapshot, snapshot, prior_attempts) do
    decision = snapshot["last_planner_decision"] || %{}

    workflow_state =
      opts
      |> initial_workflow_state()
      |> WorkflowState.record_planner(decision,
        attempt_id: workflow_snapshot.llm_attempt_id,
        status: "succeeded"
      )

    planner_state = %{
      decision: decision,
      attempts: prior_attempts,
      attempt: planner_attempt(prior_attempts, workflow_snapshot)
    }

    complete_from_native_tools(
      opts,
      empty_tool_state(planner_state, opts),
      workflow_state
    )
  end

  defp final_answer_resume_snapshot?(%{phase: "planner"}, snapshot) when is_map(snapshot) do
    decision = snapshot["last_planner_decision"] || %{}

    snapshot_integer(snapshot["tool_rounds_used"]) == 0 and
      not Enum.any?(snapshot["terminal"] || %{}) and
      PlannerDecision.turn_action(decision) in ["answer_now", "final_answer", "capability_gap"] and
      not simple_native_answer?(decision)
  end

  defp final_answer_resume_snapshot?(_workflow_snapshot, _snapshot), do: false

  defp complete_from_native_planner(
         %{} = opts,
         %{decision: decision} = planner_state,
         planner_messages,
         workflow_state
       ) do
    with :ok <- maybe_cancel_workflow(opts, "after_initial_planner") do
      case PlannerDecision.turn_action(decision) do
        "answer_now" ->
          if simple_native_answer?(decision) do
            complete_native_fast_path(opts, planner_state, workflow_state)
          else
            complete_from_native_tools(
              opts,
              empty_tool_state(planner_state, opts),
              workflow_state
            )
          end

        "needs_clarification" ->
          complete_native_fast_path(opts, planner_state, workflow_state)

        "final_answer" ->
          complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)

        "capability_gap" ->
          notify_workflow_progress(opts, "capability_review")
          complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)

        "tool_assessment" ->
          if native_tool_orchestration?(Map.fetch!(opts, :llm_opts)) and
               WorkflowState.tool_rounds_remaining(workflow_state) > 0 do
            run_native_tool_round(
              opts,
              planner_state,
              planner_messages,
              1,
              workflow_state
            )
          else
            complete_from_native_tools(
              opts,
              empty_tool_state(planner_state, opts),
              workflow_state
            )
          end
      end
    end
  end

  defp complete_after_tools(%{} = opts, tool_state, after_planner_state, workflow_state) do
    tool_state =
      tool_state
      |> Map.put(:attempts, after_planner_state.attempts)
      |> Map.put(:planner_decision, after_planner_state.decision)

    with :ok <- maybe_cancel_workflow(opts, "after_tool_planner") do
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

        "capability_gap" ->
          notify_workflow_progress(opts, "capability_review")
          complete_from_native_tools(opts, tool_state, workflow_state)

        "tool_assessment" ->
          :tool_assessment
      end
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

      {:error, failure} ->
        {:error, failure}

      :continue ->
        complete_from_native_tools(opts, empty_tool_state(planner_state, opts), workflow_state)
    end
  end

  defp run_native_tool_round(
         %{} = opts,
         planner_state,
         planner_messages,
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

    notify_workflow_progress(opts, "checking_catalog")

    with :ok <- maybe_cancel_workflow(opts, "before_tool_orchestrator"),
         {:ok, tool_prompt} <-
           PromptBuilder.build_tool_orchestrator(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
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
             llm_opts: tool_round_llm_opts(llm_opts, planner_state),
             workflow_contract: workflow_contract,
             prior_attempts: planner_state.attempts,
             tool_round: round,
             ops: ops
           }) do
      workflow_state = record_tool_workflow_state(opts, workflow_state, tool_state)
      planner_stage = WorkflowState.planner_stage_after_tools(workflow_state)

      workflow_state =
        if planner_stage == WorkflowState.terminal_decision_stage() do
          WorkflowState.require_terminal_decision(
            workflow_state,
            terminal_reason_after_tools(workflow_state)
          )
        else
          workflow_state
        end

      allowed_next_actions =
        WorkflowState.allowed_next_actions_for_planner_stage(planner_stage, workflow_state)

      notify_workflow_progress(opts, "validating_evidence")

      with :ok <- maybe_cancel_workflow(opts, "before_tool_planner"),
           {:ok, after_prompt} <-
             PromptBuilder.build_planner_with_tool_state(scope, session, user_message,
               assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
               prompt_budget: call!(ops, :prompt_budget).(attrs),
               recent_messages: planner_messages,
               grounding_context: tool_state.grounding_context || grounding_context,
               planner_state: planner_state,
               tool_state: tool_state,
               workflow_state: workflow_state,
               llm_opts: llm_opts,
               workflow_contract: workflow_contract,
               planner_stage: planner_stage,
               allowed_next_actions: allowed_next_actions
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
               planner_stage: planner_stage,
               allowed_next_actions: allowed_next_actions,
               prior_attempts: tool_state.attempts,
               attempt_number: length(tool_state.attempts) + 1,
               ops: ops
             }) do
        workflow_state = record_planner_workflow_state(opts, workflow_state, after_planner_state)

        case complete_after_tools(opts, tool_state, after_planner_state, workflow_state) do
          :tool_assessment ->
            case WorkflowState.authorize_evidence_review_tool_retry(
                   workflow_state,
                   after_planner_state.decision
                 ) do
              {:ok, _retry} ->
                run_native_tool_round(
                  %{opts | grounding_context: tool_state.grounding_context || grounding_context},
                  after_planner_state,
                  planner_messages,
                  round + 1,
                  workflow_state
                )

              {:error, reason} ->
                workflow_state = WorkflowState.require_terminal_decision(workflow_state, reason)

                run_terminal_decision(
                  %{opts | grounding_context: tool_state.grounding_context || grounding_context},
                  after_planner_state,
                  tool_state,
                  planner_messages,
                  workflow_state
                )
            end

          result ->
            result
        end
      else
        {:cancelled, _turn} = cancelled ->
          cancelled

        {:error, %{attempts: attempts} = failure} when is_list(attempts) ->
          failure = link_failed_phase_attempts(opts, workflow_state, "planner", failure)

          recover_after_tool_planner_failure(
            opts,
            planner_state,
            tool_state,
            planner_messages,
            workflow_state,
            planner_stage,
            failure
          )
      end
    else
      {:cancelled, _turn} = cancelled ->
        cancelled

      {:error, %{attempts: attempts} = failure} when is_list(attempts) ->
        {:error, link_failed_phase_attempts(opts, workflow_state, "tool_orchestrator", failure)}

      error ->
        error
    end
  end

  defp recover_after_tool_planner_failure(
         %{} = opts,
         planner_state,
         tool_state,
         planner_messages,
         %WorkflowState{} = workflow_state,
         planner_stage,
         %{attempts: attempts, reason: %LLMError{} = error} = failure
       ) do
    if recoverable_evidence_review_failure?(planner_stage, workflow_state, tool_state, error) do
      notify_workflow_progress(opts, "recovery_check")

      decision = Map.get(planner_state, :decision) || Map.get(tool_state, :planner_decision)

      planner_state =
        planner_state
        |> Map.put(:attempts, attempts)
        |> Map.put(:decision, decision)

      tool_state =
        tool_state
        |> Map.put(:attempts, attempts)
        |> Map.put(:planner_decision, decision)

      workflow_state =
        WorkflowState.require_terminal_decision(
          workflow_state,
          terminal_reason_from_evidence_review_failure(error)
        )

      run_terminal_decision(
        %{
          opts
          | grounding_context:
              tool_state.grounding_context || Map.fetch!(opts, :grounding_context)
        },
        planner_state,
        tool_state,
        planner_messages,
        workflow_state
      )
    else
      {:error, failure}
    end
  end

  defp recover_after_tool_planner_failure(
         _opts,
         _planner_state,
         _tool_state,
         _planner_messages,
         _workflow_state,
         _planner_stage,
         failure
       ) do
    {:error, failure}
  end

  defp recoverable_evidence_review_failure?(
         planner_stage,
         %WorkflowState{} = workflow_state,
         tool_state,
         %LLMError{} = error
       ) do
    planner_stage == WorkflowState.evidence_review_stage() and
      WorkflowState.planner_attempts_remaining(workflow_state) > 0 and
      evidence_review_failure_recoverable?(error) and
      tool_state_present?(tool_state)
  end

  defp evidence_review_failure_recoverable?(%LLMError{type: type})
       when type in [:invalid_response, :timeout],
       do: true

  defp evidence_review_failure_recoverable?(%LLMError{}), do: false

  defp terminal_reason_from_evidence_review_failure(%LLMError{type: :timeout}),
    do: "evidence_review_planner_timeout"

  defp terminal_reason_from_evidence_review_failure(%LLMError{
         metadata: %{"contract_failure" => failure}
       })
       when is_binary(failure) and failure != "",
       do: "evidence_review_contract_failure"

  defp terminal_reason_from_evidence_review_failure(%LLMError{}),
    do: "evidence_review_planner_failed"

  defp tool_state_present?(%{} = tool_state) do
    positive?(Map.get(tool_state, :tool_rounds)) or
      present_list?(Map.get(tool_state, :tool_names)) or
      positive?(Map.get(tool_state, :candidate_count)) or
      positive?(get_in(tool_state, [:tool_chain_summary, "tool_result_count"])) or
      positive?(get_in(tool_state, [:tools_evidence, "tool_result_count"])) or
      present_string?(Map.get(tool_state, :tool_loop_conclusion))
  end

  defp positive?(value) when is_integer(value), do: value > 0
  defp positive?(_value), do: false

  defp present_list?(value) when is_list(value), do: value != []
  defp present_list?(_value), do: false

  defp present_string?(value) when is_binary(value), do: String.trim(value) != ""
  defp present_string?(_value), do: false

  defp terminal_reason_after_tools(%WorkflowState{} = workflow_state) do
    cond do
      WorkflowState.tool_round_limit_reached?(workflow_state) ->
        "tool_round_limit_reached"

      WorkflowState.planner_attempts_remaining(workflow_state) <= 1 ->
        "planner_attempt_limit_reached"

      true ->
        "server_policy"
    end
  end

  defp run_terminal_decision(
         %{} = opts,
         planner_state,
         tool_state,
         planner_messages,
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
    planner_stage = WorkflowState.terminal_decision_stage()

    allowed_next_actions =
      WorkflowState.allowed_next_actions_for_planner_stage(planner_stage, workflow_state)

    notify_workflow_progress(opts, "validating_evidence")

    with :ok <- maybe_cancel_workflow(opts, "before_terminal_planner"),
         {:ok, terminal_prompt} <-
           PromptBuilder.build_planner_with_tool_state(scope, session, user_message,
             assistant_profile: call!(ops, :assistant_profile).(scope, attrs),
             prompt_budget: call!(ops, :prompt_budget).(attrs),
             recent_messages: planner_messages,
             grounding_context: tool_state.grounding_context || grounding_context,
             planner_state: planner_state,
             tool_state: tool_state,
             workflow_state: workflow_state,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             planner_stage: planner_stage,
             allowed_next_actions: allowed_next_actions
           ),
         {:ok, terminal_planner_state} <-
           PlannerPhase.run(%{
             scope: scope,
             session: session,
             user_message: user_message,
             planner_prompt: terminal_prompt,
             attrs: attrs,
             grounding_context: tool_state.grounding_context || grounding_context,
             retrieval_trace: retrieval_trace,
             llm_opts: llm_opts,
             workflow_contract: workflow_contract,
             workflow_phase: "planner",
             planner_stage: planner_stage,
             allowed_next_actions: allowed_next_actions,
             prior_attempts: planner_state.attempts,
             attempt_number: length(planner_state.attempts) + 1,
             ops: ops
           }) do
      workflow_state = record_planner_workflow_state(opts, workflow_state, terminal_planner_state)

      case complete_after_tools(opts, tool_state, terminal_planner_state, workflow_state) do
        :tool_assessment ->
          complete_from_native_tools(opts, tool_state, workflow_state)

        result ->
          result
      end
    else
      {:cancelled, _turn} = cancelled ->
        cancelled

      {:error, %{attempts: attempts} = failure} when is_list(attempts) ->
        {:error, link_failed_phase_attempts(opts, workflow_state, "planner", failure)}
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

    notify_workflow_progress(opts, "preparing_answer")

    attrs =
      attrs
      |> put_attr(:tools_evidence, tool_state.tools_evidence)
      |> put_attr(:tool_chain_summary, tool_state.tool_chain_summary)
      |> put_attr(:tool_loop_conclusion, tool_state.tool_loop_conclusion)
      |> put_attr(:tool_loop_assessment, Map.get(tool_state, :tool_loop_assessment))
      |> put_attr(:workflow_state, workflow_state)
      |> put_attr(:llm_opts, llm_opts)
      |> put_attr(:workflow_contract, workflow_contract)

    with :ok <- maybe_cancel_workflow(opts, "before_final_answer"),
         {:ok, answer_prompt} <-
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
             planner_state: final_answer_planner_state(llm_opts, tool_state),
             tool_state: tool_state,
             ops: ops
           }) do
      _workflow_state = record_final_workflow_state(opts, workflow_state, result)

      {:ok, result}
    else
      {:cancelled, _turn} = cancelled ->
        cancelled

      {:error, %{attempts: attempts} = failure} when is_list(attempts) ->
        {:error, link_failed_phase_attempts(opts, workflow_state, "final_answer", failure)}

      error ->
        error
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
        planner_stage: Map.get(planner_state, :planner_stage),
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

  defp link_failed_phase_attempts(
         %{} = opts,
         %WorkflowState{} = workflow_state,
         failed_phase,
         %{attempts: attempts} = failure
       ) do
    metadata = WorkflowState.metadata(workflow_state)
    snapshot = latest_snapshot_for_turn(opts)

    resume_metadata =
      %{
        "workflow_state_resume_hash" => metadata["state_hash"],
        "workflow_state_resume_phase_index" => metadata["phase_index"],
        "workflow_state_resume_available" => true
      }
      |> maybe_put(
        "workflow_state_resume_snapshot_id",
        snapshot && snapshot.id
      )
      |> maybe_put(
        "workflow_state_resume_snapshot_phase",
        snapshot && snapshot.phase
      )
      |> maybe_put(
        "workflow_state_resume_snapshot_hash",
        snapshot && snapshot.state_hash
      )

    attempts =
      Enum.map(attempts, fn attempt ->
        if failed_phase_attempt?(attempt, failed_phase) do
          case Attempts.merge_metadata(Map.fetch!(opts, :scope), attempt, resume_metadata) do
            {:ok, updated_attempt} -> updated_attempt
            _error -> attempt
          end
        else
          attempt
        end
      end)

    %{failure | attempts: attempts}
  end

  defp latest_snapshot_for_turn(%{} = opts) do
    attrs = Map.fetch!(opts, :attrs)

    case fetch_attr(attrs, :turn) do
      %{} = turn -> WorkflowStateSnapshots.latest_for_turn(Map.fetch!(opts, :scope), turn)
      _other -> nil
    end
  end

  defp failed_phase_attempt?(%{status: "failed", metadata: metadata}, phase)
       when is_map(metadata) do
    fetch_attr(metadata, :workflow_phase) == phase
  end

  defp failed_phase_attempt?(_attempt, _phase), do: false

  defp final_answer_failed?(attempts) when is_list(attempts),
    do: Enum.any?(attempts, &failed_phase_attempt?(&1, "final_answer"))

  defp final_answer_succeeded?(attempts) when is_list(attempts) do
    Enum.any?(attempts, fn
      %{status: "succeeded", metadata: metadata} when is_map(metadata) ->
        fetch_attr(metadata, :workflow_phase) == "final_answer"

      _attempt ->
        false
    end)
  end

  defp retried_turn?(%{retry_count: retry_count}) when is_integer(retry_count),
    do: retry_count > 0

  defp retried_turn?(_turn), do: false

  defp planner_attempt(attempts, workflow_snapshot) when is_list(attempts) do
    Enum.find(attempts, fn attempt ->
      attempt.id == workflow_snapshot.llm_attempt_id
    end)
  end

  defp snapshot_integer(value) when is_integer(value), do: value

  defp snapshot_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> 0
    end
  end

  defp snapshot_integer(_value), do: 0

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
    ops = Map.fetch!(opts, :ops)

    case call!(ops, :list_recent_messages).(scope, session) do
      messages when is_list(messages) ->
        {:ok, session, messages}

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

  defp final_answer_planner_state(llm_opts, tool_state) do
    %{
      native_tool_orchestration: native_tool_orchestration?(llm_opts),
      decision: tool_state.planner_decision
    }
  end

  defp tool_round_llm_opts(llm_opts, %{decision: decision}) do
    case PlannerDecision.tool_activity_text(decision) do
      "" -> llm_opts
      text -> Keyword.put(llm_opts, :tool_activity_text, text)
    end
  end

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

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(nil), do: true
  defp blank?(_value), do: false

  defp notify_workflow_progress(%{} = opts, phase_id) do
    ops = Map.fetch!(opts, :ops)

    case Map.get(ops, :notify_workflow_progress) do
      fun when is_function(fun, 3) ->
        fun.(Map.fetch!(opts, :scope), Map.fetch!(opts, :attrs), phase_id)

      _other ->
        :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp maybe_cancel_workflow(%{} = opts, checkpoint) do
    ops = Map.fetch!(opts, :ops)

    case Map.get(ops, :maybe_cancel_workflow) do
      fun when is_function(fun, 3) ->
        fun.(Map.fetch!(opts, :scope), Map.fetch!(opts, :attrs), checkpoint)

      _other ->
        :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
