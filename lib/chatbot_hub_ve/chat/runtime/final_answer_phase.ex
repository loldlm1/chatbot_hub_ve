defmodule ChatbotHubVe.Chat.Runtime.FinalAnswerPhase do
  @moduledoc """
  Final answer phase execution for planned answers.

  The module owns final prompt decoration, structured answer normalization,
  assistant message persistence, trace completion, and workflow-step status for
  the planned final-answer provider call.
  """

  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.OpenRouterModelFallbackRetry
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.StructuredOutputAudits

  @retryable_final_contract_failures ~w(
    blank_answer_text
    invalid_answer_text
    invalid_json
    missing_required_fields
    invalid_presentation_contract
    invalid_selected_products
    unexpected_final_tool_calls
  )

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

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "final_answer", %{
        "workflow_contract" => workflow_contract
      })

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

    with {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_phase).(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             llm_opts: answer_opts,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             attempt_number: answer_attempt_number
           }),
         {:ok, result} <-
           handle_successful_response_with_retry(%{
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
      call!(ops, :complete_workflow_step).(scope, step, "succeeded", result.attempt, %{
        "final_effort" => reasoning.effort,
        "final_effort_source" => "tenant_settings",
        "evidence_status" => get_in(tool_state, [:tools_evidence, "evidence_status"]),
        "matched_count" => get_in(tool_state, [:tools_evidence, "matched_count"]),
        "filtered_count" => get_in(tool_state, [:tools_evidence, "filtered_count"]),
        "answer_source" => "final_provider"
      })

      {:ok, Map.put(result, :workflow_step, step)}
    else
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
           RecommendationPresentation.normalize_response(response, grounding_context),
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

  defp successful_attempt_count(attempts) when is_list(attempts) do
    Enum.count(attempts, &(&1.status == "succeeded"))
  end

  defp successful_attempt_count(_attempts), do: 0

  defp retry_index(llm_opts), do: Keyword.get(llm_opts, :phase_retry_index, 0) + 1

  defp maybe_put_native_structured_outputs(llm_opts) do
    if native_tool_orchestration?(llm_opts) do
      Keyword.put(llm_opts, :structured_outputs, true)
    else
      llm_opts
    end
  end

  defp maybe_append_planner_state(final_prompt, %{native_tool_orchestration: true}),
    do: final_prompt

  defp maybe_append_planner_state(final_prompt, %{decision: decision}) when is_map(decision),
    do: PromptBuilder.append_planner_state(final_prompt, decision)

  defp maybe_append_planner_state(final_prompt, _planner_state), do: final_prompt

  defp native_tool_orchestration?(llm_opts),
    do: Keyword.get(llm_opts, :native_tool_orchestration) == true

  defp handle_successful_response_with_retry(%{} = opts) do
    case handle_successful_response(opts) do
      {:error, %{reason: %LLMError{} = error} = failure} ->
        maybe_retry_openrouter_primary_model_contract(opts, failure, error)

      result ->
        result
    end
  end

  defp maybe_retry_openrouter_primary_model_contract(%{} = opts, failure, %LLMError{} = error) do
    cond do
      OpenRouterModelFallbackRetry.eligible?(opts, error) ->
        retry_openrouter_primary_model_contract(opts, failure)

      OpenRouterModelFallbackRetry.ordered_route_fallback_eligible?(
        opts,
        error,
        failure.attempts
      ) ->
        retry_openrouter_ordered_route_fallback(opts, failure, error)

      true ->
        maybe_retry_structured_contract_failure(opts, failure, error)
    end
  end

  defp retry_openrouter_primary_model_contract(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           answer_opts: answer_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts}
       ) do
    retry_opts =
      opts
      |> OpenRouterModelFallbackRetry.retry_opts(answer_opts)
      |> Keyword.put(:phase_retry_index, retry_index(answer_opts))

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase).(%{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: retry_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt_number: next_attempt_number
         }) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:answer_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response_with_retry()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

  defp retry_openrouter_ordered_route_fallback(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           answer_opts: answer_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts},
         %LLMError{} = error
       ) do
    retry_opts =
      opts
      |> OpenRouterModelFallbackRetry.ordered_route_fallback_opts(answer_opts, attempts, error)
      |> Keyword.put(:phase_retry_index, retry_index(answer_opts))

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase).(%{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: retry_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt_number: next_attempt_number
         }) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:answer_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response_with_retry()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

  defp maybe_retry_structured_contract_failure(
         %{answer_opts: answer_opts} = opts,
         failure,
         %LLMError{
           type: :invalid_response,
           metadata: %{"contract_failure" => contract_failure}
         }
       )
       when contract_failure in @retryable_final_contract_failures do
    if Keyword.get(answer_opts, :structured_contract_retry) == true or
         not ResponseRetryBudget.allowed?(answer_opts) do
      {:error, failure}
    else
      retry_structured_contract_failure(opts, failure)
    end
  end

  defp maybe_retry_structured_contract_failure(_opts, failure, _error), do: {:error, failure}

  defp retry_structured_contract_failure(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           answer_opts: answer_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts}
       ) do
    retry_opts =
      answer_opts
      |> ResponseRetryBudget.consume()
      |> Keyword.put(:structured_contract_retry, true)
      |> Keyword.put(:retry_policy, "structured_contract_retry")
      |> Keyword.put(:phase_retry_index, retry_index(answer_opts))

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase).(%{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: retry_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt_number: next_attempt_number
         }) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:answer_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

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

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
