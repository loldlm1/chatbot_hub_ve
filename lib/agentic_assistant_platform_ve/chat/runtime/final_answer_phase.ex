defmodule AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhase do
  @moduledoc """
  Final answer phase execution for planned answers.

  The module owns final prompt decoration, structured answer normalization,
  assistant message persistence, trace completion, and workflow-step status for
  the planned final-answer provider call.
  """

  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits

  def run(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    final_prompt = Map.fetch!(opts, :final_prompt)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    tool_state = Map.fetch!(opts, :tool_state)
    ops = Map.fetch!(opts, :ops)

    step_metadata =
      %{
        "workflow_contract" => workflow_contract
      }
      |> Map.merge(planner_route_metadata(planner_state))

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "final_answer", step_metadata)

    final_prompt =
      final_prompt
      |> maybe_append_planner_state(planner_state)
      |> append_prompt_messages(tool_state.tool_messages)

    reasoning = reasoning_for_tenant_settings(llm_opts)

    request =
      call!(ops, :build_phase_request).(
        scope,
        session,
        final_prompt,
        attrs,
        grounding_context,
        "final_answer",
        RecommendationPresentation.response_format(),
        reasoning
      )

    answer_opts =
      llm_opts
      |> final_answer_opts()
      |> put_phase_call_metadata("final_answer", tool_state.attempts)

    answer_attempt_number = length(tool_state.attempts) + 1

    with :ok <- maybe_cancel_workflow(ops, scope, attrs, "before_final_provider"),
         {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_strict_phase).(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             llm_opts: answer_opts,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             attempt_number: answer_attempt_number,
             workflow_cancel_check:
               workflow_cancel_check(ops, scope, attrs, "final_provider_attempt"),
             validator: fn response ->
               validate_final_answer_response(response, grounding_context, planner_state)
             end
           }),
         :ok <-
           maybe_fail_cancelled_response(
             ops,
             scope,
             attrs,
             started_attempt,
             response,
             "after_final_provider"
           ),
         {:ok, result} <-
           handle_successful_response(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             answer_opts: answer_opts,
             started_attempt: started_attempt,
             attempts: tool_state.attempts ++ failed_attempts,
             response: response,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             planner_state: planner_state,
             ops: ops
           }) do
      completion_metadata =
        %{
          "final_effort" => reasoning.effort,
          "final_effort_source" => "tenant_settings",
          "evidence_status" => get_in(tool_state, [:tools_evidence, "evidence_status"]),
          "matched_count" => get_in(tool_state, [:tools_evidence, "matched_count"]),
          "filtered_count" => get_in(tool_state, [:tools_evidence, "filtered_count"]),
          "answer_source" => "final_provider"
        }
        |> Map.merge(planner_route_metadata(planner_state))

      call!(ops, :complete_workflow_step).(
        scope,
        step,
        "succeeded",
        result.attempt,
        completion_metadata
      )

      {:ok, Map.put(result, :workflow_step, step)}
    else
      {:cancelled, _turn} = cancelled ->
        call!(ops, :complete_workflow_step).(
          scope,
          step,
          "skipped",
          nil,
          %{"reason" => "cancelled", "cancellation_checkpoint" => "final_answer"}
        )

        cancelled

      {:error, %{attempts: attempts, reason: %LLMError{} = error} = failure} ->
        failed_attempt = List.last(attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)
        {:error, failure}
    end
  end

  def handle_successful_response(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    started_attempt = Map.fetch!(opts, :started_attempt)
    attempts = Map.fetch!(opts, :attempts)
    response = Map.fetch!(opts, :response)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    ops = Map.fetch!(opts, :ops)
    raw_response = response

    if response.tool_calls not in [nil, []] do
      {:error,
       %{
         session: session,
         user_message: user_message,
         attempts: attempts,
         reason:
           LLMError.invalid_response("Assistant answer returned unexpected tool calls", %{
             "contract_failure" => "unexpected_final_tool_calls"
           })
       }}
    else
      do_handle_successful_response(%{
        scope: scope,
        session: session,
        user_message: user_message,
        started_attempt: started_attempt,
        attempts: attempts,
        response: response,
        raw_response: raw_response,
        grounding_context: grounding_context,
        retrieval_trace: retrieval_trace,
        planner_state: Map.get(opts, :planner_state, %{}),
        ops: ops
      })
    end
  end

  defp do_handle_successful_response(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    started_attempt = Map.fetch!(opts, :started_attempt)
    attempts = Map.fetch!(opts, :attempts)
    response = Map.fetch!(opts, :response)
    raw_response = Map.fetch!(opts, :raw_response)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    ops = Map.fetch!(opts, :ops)

    with {:ok, response, presentation} <-
           RecommendationPresentation.normalize_response(response, grounding_context,
             planner_state: Map.get(opts, :planner_state, %{})
           ),
         public_grounding <-
           RecommendationPresentation.public_grounding_metadata(
             grounding_context,
             presentation
           ),
         {:ok, %{session: session, message: assistant_message}} <-
           call!(ops, :append_assistant_message).(
             scope,
             session,
             response.content,
             metadata: call!(ops, :assistant_metadata).(response, public_grounding)
           ) do
      {:ok, attempt} =
        Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

      _ignored = StructuredOutputAudits.capture_response(scope, attempt, raw_response)

      call!(ops, :maybe_mark_trace_completed).(
        scope,
        retrieval_trace,
        assistant_message,
        attempt
      )

      {:ok,
       %{
         session: session,
         user_message: user_message,
         assistant_message: assistant_message,
         grounding_context: grounding_context,
         retrieval_trace: retrieval_trace,
         attempt: attempt,
         attempts: attempts ++ [attempt],
         runtime_warnings: []
       }}
    else
      {:error, %LLMError{} = error} ->
        {:ok, failed_attempt} =
          Attempts.mark_failed_from_response(scope, started_attempt, error, response)

        _ignored =
          StructuredOutputAudits.capture_response(scope, failed_attempt, response,
            contract_failure: error.metadata["contract_failure"]
          )

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}

      {:error, reason} ->
        error =
          LLMError.invalid_response("Assistant message could not be stored", %{
            reason: inspect(reason)
          })

        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}
    end
  end

  defp final_answer_opts(llm_opts) do
    llm_opts
    |> Keyword.put(:tools_enabled, false)
    |> Keyword.put(:final_answer_tool_loop_enabled, false)
    |> maybe_put_native_structured_outputs()
  end

  defp put_phase_call_metadata(llm_opts, attempt_type, prior_attempts) do
    llm_opts
    |> Keyword.put(:attempt_type, attempt_type)
    |> Keyword.put(:phase_call_index, successful_attempt_count(prior_attempts) + 1)
    |> Keyword.put_new(:phase_retry_index, 0)
  end

  defp maybe_fail_cancelled_response(
         ops,
         scope,
         attrs,
         started_attempt,
         %Response{} = response,
         checkpoint
       ) do
    case maybe_cancel_workflow(ops, scope, attrs, checkpoint) do
      {:cancelled, _turn} = cancelled ->
        error =
          LLMError.stream_aborted("Assistant response was cancelled before storage", %{
            "failure_category" => "client_cancelled",
            "workflow_phase" => "final_answer",
            "cancellation_checkpoint" => checkpoint
          })

        _failed_attempt =
          case Attempts.mark_failed_from_response(scope, started_attempt, error, response) do
            {:ok, attempt} -> attempt
            {:error, _reason} -> started_attempt
          end

        cancelled

      :ok ->
        :ok
    end
  end

  defp workflow_cancel_check(ops, scope, attrs, prefix) do
    fn checkpoint ->
      maybe_cancel_workflow(ops, scope, attrs, "#{prefix}:#{checkpoint}")
    end
  end

  defp maybe_cancel_workflow(ops, scope, attrs, checkpoint) do
    case Map.get(ops, :maybe_cancel_workflow) do
      fun when is_function(fun, 3) -> fun.(scope, attrs, checkpoint)
      _other -> :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp successful_attempt_count(attempts) when is_list(attempts) do
    Enum.count(attempts, &(&1.status == "succeeded"))
  end

  defp successful_attempt_count(_attempts), do: 0

  defp maybe_put_native_structured_outputs(llm_opts) do
    if native_tool_orchestration?(llm_opts) do
      Keyword.put(llm_opts, :structured_outputs, true)
    else
      llm_opts
    end
  end

  defp planner_route_metadata(%{decision: decision}) when is_map(decision) do
    %{
      "planner_turn_action" => PlannerDecision.turn_action(decision),
      "planner_capability_gap_category" => Map.get(decision, :capability_gap_category)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp planner_route_metadata(_planner_state), do: %{}

  defp maybe_append_planner_state(final_prompt, %{native_tool_orchestration: true}),
    do: final_prompt

  defp maybe_append_planner_state(final_prompt, %{decision: decision}) when is_map(decision),
    do: PromptBuilder.append_planner_state(final_prompt, decision)

  defp maybe_append_planner_state(final_prompt, _planner_state), do: final_prompt

  defp native_tool_orchestration?(llm_opts),
    do: Keyword.get(llm_opts, :native_tool_orchestration) == true

  defp append_prompt_messages(prompt, []), do: prompt

  defp append_prompt_messages(prompt, messages) when is_list(messages) do
    messages = prompt.messages ++ messages

    prompt = %{
      prompt
      | messages: messages,
        input_hash: input_hash(messages),
        input_message_count: length(messages)
    }

    %{prompt | context_manifest: PromptManifest.rebuild(messages, prompt.context_manifest)}
  end

  defp reasoning_for_tenant_settings(llm_opts) do
    effective =
      ReasoningPolicy.clamp_effort(
        Keyword.get(llm_opts, :final_answer_reasoning_min_effort, "medium"),
        Keyword.get(llm_opts, :final_answer_reasoning_min_effort, "medium"),
        Keyword.get(llm_opts, :final_answer_reasoning_max_effort, "high")
      )

    ReasoningPolicy.for(:grounded_answer, effort: effective)
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end

  defp validate_final_answer_response(
         %Response{tool_calls: tool_calls},
         _grounding_context,
         _planner_state
       )
       when tool_calls not in [nil, []] do
    {:error,
     LLMError.invalid_response("Assistant answer returned unexpected tool calls", %{
       "contract_failure" => "unexpected_final_tool_calls"
     })}
  end

  defp validate_final_answer_response(%Response{} = response, grounding_context, planner_state) do
    case RecommendationPresentation.normalize_response(response, grounding_context,
           planner_state: planner_state
         ) do
      {:ok, _response, presentation} -> {:ok, presentation}
      {:error, %LLMError{} = error} -> {:error, error}
    end
  end

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
