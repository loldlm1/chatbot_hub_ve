defmodule ChatbotHubVe.Chat.Runtime.ChatAttemptAdapter do
  @moduledoc """
  Bridges chat phase attempts into the shared LLM attempt retry policy.

  Chat phases still use `AttemptRunner.complete_phase/1` for provider execution,
  tenant-scoped `LLM.Attempt` rows, context manifests, and structured-output
  audit capture. This adapter owns the post-response contract-failure retry
  decision so planner and final-answer phases do not carry OpenRouter-specific
  retry branches.
  """

  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.AttemptPlan
  alias ChatbotHubVe.LLM.AttemptPlanMetadata
  alias ChatbotHubVe.LLM.AttemptRetryPolicy
  alias ChatbotHubVe.LLM.AttemptRuntime.Result
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.ContractFailure
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.Tenants.Scope

  @doc """
  Retries a chat phase after a local post-response contract failure.

  The caller passes the original phase opts, the failure returned after marking
  the started attempt failed, and a success callback that re-validates the next
  provider response. The adapter returns the same `{:ok, result}` /
  `{:error, failure}` shape used by planner and final-answer phases.
  """
  def retry_phase(%{
        opts: %{} = opts,
        failure: %{attempts: attempts} = failure,
        error: %LLMError{} = error,
        phase_opts_key: phase_opts_key,
        on_success: on_success
      })
      when is_atom(phase_opts_key) and is_function(on_success, 1) do
    request = Map.fetch!(opts, :request)
    phase_opts = Map.fetch!(opts, phase_opts_key)
    result = failed_result(failure, error, request, phase_opts)
    decision = AttemptRetryPolicy.decide(result, phase_opts, attempts)
    failure = maybe_annotate_failed_attempt(opts, failure, result, decision)

    case decision.action do
      :stop ->
        {:error, failure}

      :retry_same_route ->
        retry_with_decision(opts, phase_opts_key, failure, decision, on_success)

      :ordered_route_fallback ->
        retry_with_decision(opts, phase_opts_key, failure, decision, on_success)
    end
  end

  @doc """
  Builds the shared runtime result used for retry-policy decisions.
  """
  def failed_result(
        %{attempts: attempts},
        %LLMError{} = error,
        %Request{} = request,
        phase_opts
      )
      when is_list(phase_opts) do
    failed_attempt = List.last(List.wrap(attempts))
    plan = plan_from_failed_attempt(failed_attempt, request, phase_opts)
    classification = ContractFailure.classify(error)

    %Result{
      status: status_from_error(error),
      plan: plan,
      error: error,
      classification: classification,
      metadata:
        AttemptPlanMetadata.from_plan(plan, %{
          "status" => "failed",
          "failure_category" => classification.category,
          "contract_failure" => classification.failure
        })
    }
  end

  @doc """
  Exposes the pure retry decision for focused tests and future callers.
  """
  def retry_decision(
        %{attempts: attempts} = failure,
        %LLMError{} = error,
        %Request{} = request,
        phase_opts
      )
      when is_list(phase_opts) do
    failure
    |> failed_result(error, request, phase_opts)
    |> AttemptRetryPolicy.decide(phase_opts, attempts)
  end

  defp retry_with_decision(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         phase_opts_key,
         %{attempts: attempts},
         %AttemptRetryPolicy.Decision{} = decision,
         on_success
       ) do
    retry_opts = decision.llm_opts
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
        |> Map.put(phase_opts_key, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, merge_attempts(attempts, retry_failed_attempts))
        |> Map.put(:response, response)
        |> on_success.()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: merge_attempts(attempts, retry_attempts)}}

      {:error, %LLMError{} = retry_error} ->
        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts,
           reason: retry_error
         }}
    end
  end

  defp maybe_annotate_failed_attempt(
         %{scope: %Scope{} = scope},
         %{attempts: attempts} = failure,
         %Result{} = result,
         %AttemptRetryPolicy.Decision{} = decision
       ) do
    case List.last(List.wrap(attempts)) do
      %Attempt{} = attempt ->
        metadata =
          result.metadata
          |> Map.merge(%{
            "attempt_runtime_decision" => Atom.to_string(decision.action),
            "response_retry_decision" => response_retry_decision(decision),
            "terminal_failure_reason" => terminal_failure_reason(decision),
            "llm_response_retry_remaining" =>
              AttemptRetryPolicy.response_retry_remaining(decision.llm_opts)
          })
          |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
          |> Map.new()

        case Attempts.merge_metadata(scope, attempt, metadata) do
          {:ok, updated_attempt} -> %{failure | attempts: replace_last(attempts, updated_attempt)}
          _error -> failure
        end

      _other ->
        failure
    end
  end

  defp maybe_annotate_failed_attempt(_opts, failure, _result, _decision), do: failure

  defp response_retry_decision(%AttemptRetryPolicy.Decision{action: :retry_same_route}),
    do: "route_retry"

  defp response_retry_decision(%AttemptRetryPolicy.Decision{action: :ordered_route_fallback}),
    do: "ordered_route_fallback"

  defp response_retry_decision(%AttemptRetryPolicy.Decision{action: :stop}),
    do: "terminal_phase_failure"

  defp terminal_failure_reason(%AttemptRetryPolicy.Decision{action: :stop, reason: reason}),
    do: reason

  defp terminal_failure_reason(_decision), do: nil

  defp replace_last([_last], updated), do: [updated]
  defp replace_last([head | tail], updated), do: [head | replace_last(tail, updated)]
  defp replace_last([], _updated), do: []

  defp plan_from_failed_attempt(%Attempt{} = attempt, %Request{} = request, phase_opts) do
    metadata = attempt.metadata || %{}
    request_metadata = request.metadata || %{}
    route_model = route_model(attempt, request, phase_opts, metadata)

    AttemptPlan.new!(%{
      provider:
        first_present([
          metadata["requested_provider"],
          attempt.provider,
          Keyword.get(phase_opts, :provider)
        ]),
      model: route_model,
      requested_provider: metadata["requested_provider"] || attempt.provider,
      requested_model: metadata["requested_model"] || route_model,
      selected_provider: metadata["requested_provider"] || attempt.provider,
      selected_model: route_model,
      route_id:
        metadata["route_id"] || request_metadata["route_id"] || Keyword.get(phase_opts, :route_id),
      candidate_route_ids: candidate_route_ids(phase_opts, metadata),
      route_candidate_id:
        metadata["route_candidate_id"] || Keyword.get(phase_opts, :route_candidate_id),
      route_candidate_index:
        metadata["route_candidate_index"] || Keyword.get(phase_opts, :route_candidate_index),
      route_candidate_role:
        metadata["route_candidate_role"] || Keyword.get(phase_opts, :route_candidate_role),
      route_candidate_models:
        metadata["route_candidate_models"] || Keyword.get(phase_opts, :route_candidate_models, []),
      attempt_type: metadata["attempt_type"] || Keyword.get(phase_opts, :attempt_type),
      workflow_phase: metadata["workflow_phase"] || request_metadata["workflow_phase"],
      retry_policy: metadata["retry_policy"] || Keyword.get(phase_opts, :retry_policy),
      phase_retry_index:
        integer_value(metadata["phase_retry_index"]) ||
          integer_value(Keyword.get(phase_opts, :phase_retry_index)) ||
          0,
      route_retry_index:
        integer_value(metadata["route_retry_index"]) ||
          integer_value(Keyword.get(phase_opts, :route_retry_index)) ||
          0,
      fallback_from_route_id: Keyword.get(phase_opts, :fallback_from_route_id),
      fallback:
        Keyword.get(phase_opts, :retry_policy) ==
          AttemptRetryPolicy.ordered_route_fallback_policy(),
      fallback_reason:
        Keyword.get(phase_opts, :ordered_route_fallback_reason) ||
          Keyword.get(phase_opts, :fallback_reason),
      response_format:
        Keyword.get(phase_opts, :response_format) || request_metadata["response_format"],
      structured_outputs:
        metadata["structured_outputs_sent"] || Keyword.get(phase_opts, :structured_outputs),
      tools_enabled: metadata["tools_enabled"] || Keyword.get(phase_opts, :tools_enabled, false),
      tools: Keyword.get(phase_opts, :tools),
      tool_choice: Keyword.get(phase_opts, :tool_choice),
      token_budget_mode:
        metadata["context_budget_mode"] || request_metadata["prompt_budget_mode"],
      max_output_tokens: request.max_output_tokens,
      input_hash: request_metadata["input_hash"],
      input_message_count: request_metadata["input_message_count"],
      metadata: Map.take(metadata, ["workflow_contract", "phase_call_index"])
    })
  end

  defp plan_from_failed_attempt(_attempt, %Request{} = request, phase_opts) do
    request_metadata = request.metadata || %{}

    route_model =
      Keyword.get(phase_opts, :model) || first_model(phase_opts) || request.model || "unknown"

    AttemptPlan.new!(%{
      provider: Keyword.get(phase_opts, :provider) || "unknown",
      model: route_model,
      requested_provider: Keyword.get(phase_opts, :provider),
      requested_model: route_model,
      selected_provider: Keyword.get(phase_opts, :provider),
      selected_model: route_model,
      route_id: request_metadata["route_id"] || Keyword.get(phase_opts, :route_id),
      candidate_route_ids: Keyword.get(phase_opts, :route_ids, []),
      attempt_type: Keyword.get(phase_opts, :attempt_type),
      workflow_phase: request_metadata["workflow_phase"],
      retry_policy: Keyword.get(phase_opts, :retry_policy),
      phase_retry_index: Keyword.get(phase_opts, :phase_retry_index, 0),
      route_retry_index: Keyword.get(phase_opts, :route_retry_index, 0),
      response_format:
        Keyword.get(phase_opts, :response_format) || request_metadata["response_format"],
      structured_outputs: Keyword.get(phase_opts, :structured_outputs),
      tools_enabled: Keyword.get(phase_opts, :tools_enabled, false),
      tools: Keyword.get(phase_opts, :tools),
      tool_choice: Keyword.get(phase_opts, :tool_choice),
      token_budget_mode: request_metadata["prompt_budget_mode"],
      max_output_tokens: request.max_output_tokens,
      input_hash: request_metadata["input_hash"],
      input_message_count: request_metadata["input_message_count"]
    })
  end

  defp route_model(%Attempt{} = attempt, %Request{} = request, phase_opts, metadata) do
    first_present([
      metadata["requested_model"],
      Keyword.get(phase_opts, :model),
      first_model(phase_opts),
      request.model,
      attempt.model
    ])
  end

  defp candidate_route_ids(phase_opts, metadata) do
    phase_opts
    |> Keyword.get(:route_ids, metadata["candidate_route_ids"] || [])
    |> RouteCatalog.normalize_route_ids()
  end

  defp first_model(phase_opts) do
    phase_opts
    |> Keyword.get(:models, [])
    |> List.wrap()
    |> Enum.find(&present_string?/1)
  end

  defp status_from_error(%LLMError{} = error) do
    cond do
      ContractFailure.structured_contract_failure?(error) ->
        :contract_error

      error.type in [:budget_exceeded, :capacity_limited] ->
        :budget_or_capacity_error

      error.type == :configuration_error ->
        :terminal_no_route

      true ->
        :provider_error
    end
  end

  defp merge_attempts(attempts, retry_attempts) do
    (List.wrap(attempts) ++ List.wrap(retry_attempts))
    |> Enum.reverse()
    |> Enum.uniq_by(&attempt_key/1)
    |> Enum.reverse()
  end

  defp attempt_key(%{id: id}) when is_integer(id), do: {:id, id}
  defp attempt_key(attempt), do: {:term, :erlang.phash2(attempt)}

  defp integer_value(value) when is_integer(value) and value >= 0, do: value

  defp integer_value(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> integer
      _other -> nil
    end
  end

  defp integer_value(_value), do: nil

  defp first_present(values), do: Enum.find(values, &present_string?/1)

  defp present_string?(value), do: is_binary(value) and String.trim(value) != ""

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
