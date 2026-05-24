defmodule ChatbotHubVe.Chat.Runtime.FinalAnswerPhase do
  @moduledoc """
  Final answer phase execution for planned answers.

  The module owns final prompt decoration, structured answer normalization,
  assistant message persistence, trace completion, memory update triggering, and
  workflow-step status for the planned final-answer provider call.
  """

  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.StructuredOutputAudits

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
      call!(ops, :start_workflow_step).(scope, attrs, "answer", %{
        "workflow_contract" => workflow_contract
      })

    final_prompt =
      final_prompt
      |> PromptBuilder.append_planner_state(planner_state.decision)
      |> append_prompt_messages(tool_state.tool_messages)

    reasoning =
      planner_state.decision.recommended_final_effort
      |> reasoning_for_planner_decision(llm_opts)

    request =
      call!(ops, :build_phase_request).(
        scope,
        session,
        final_prompt,
        attrs,
        grounding_context,
        "answer",
        RecommendationPresentation.response_format(),
        reasoning
      )

    with {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_phase_with_fallback).(
             scope,
             session,
             user_message,
             request,
             Keyword.put(llm_opts, :tools_enabled, false),
             grounding_context,
             retrieval_trace,
             length(tool_state.attempts) + 1
           ),
         {:ok, result} <-
           handle_successful_response(%{
             scope: scope,
             session: session,
             user_message: user_message,
             started_attempt: started_attempt,
             attempts: tool_state.attempts ++ failed_attempts,
             response: response,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             ops: ops
           }) do
      call!(ops, :complete_workflow_step).(scope, step, "succeeded", result.attempt, %{
        "recommended_final_effort" => planner_state.decision.recommended_final_effort,
        "final_effort" => reasoning.effort,
        "evidence_status" => get_in(tool_state, [:tools_evidence, "evidence_status"]),
        "matched_count" => get_in(tool_state, [:tools_evidence, "matched_count"]),
        "filtered_count" => get_in(tool_state, [:tools_evidence, "filtered_count"]),
        "answer_source" => "final_provider"
      })

      {:ok, result}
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

      runtime_warnings =
        call!(ops, :maybe_update_session_memory).(
          scope,
          session,
          user_message,
          assistant_message,
          grounding_context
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
         runtime_warnings: runtime_warnings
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

  defp reasoning_for_planner_decision(effort, llm_opts) do
    recommended =
      case effort do
        "low" -> "low"
        "medium" -> "medium"
        "high" -> "high"
        _effort -> "medium"
      end

    effective =
      ReasoningPolicy.clamp_effort(
        recommended,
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
