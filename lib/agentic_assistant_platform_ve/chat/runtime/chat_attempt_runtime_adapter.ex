defmodule AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapter do
  @moduledoc """
  Persists strict chat phase attempts produced by `LLM.AttemptRuntime`.

  The shared LLM runtime owns strict response-format retries and ordered-route
  fallback decisions. This adapter keeps chat-specific persistence,
  tenant-scoped context manifests, provider capacity controls, and structured
  output audits in the chat boundary.
  """

  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunner
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.AttemptRetryPolicy
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Run
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.ContractFailure
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits

  @doc """
  Executes a strict chat phase through `LLM.AttemptRuntime`.

  The return shape intentionally matches `AttemptRunner.complete_phase/1` so
  planner/final phase code can keep its existing success persistence:

  - `{:ok, response, started_attempt, failed_attempts}`
  - `{:error, %{session: session, user_message: user_message, attempts: attempts, reason: error}}`
  """
  def complete_phase(
        %{
          scope: scope,
          session: %Session{} = session,
          user_message: %Message{} = user_message,
          request: %Request{} = request,
          llm_opts: llm_opts,
          grounding_context: grounding_context,
          retrieval_trace: retrieval_trace,
          attempt_number: attempt_number
        } = attrs
      )
      when is_list(llm_opts) and is_integer(attempt_number) do
    validator = Map.get(attrs, :validator)
    counter = :counters.new(1, [])

    runtime_opts =
      runtime_opts(%{
        scope: scope,
        session: session,
        user_message: user_message,
        request: request,
        llm_opts: llm_opts,
        grounding_context: grounding_context,
        retrieval_trace: retrieval_trace,
        attempt_number: attempt_number,
        validator: validator,
        counter: counter
      })

    case AttemptRuntime.complete_with_retries(request, llm_opts, runtime_opts) do
      {:ok, %Run{} = run} ->
        persist_run(scope, session, user_message, request, run, attempt_number)

      {:error, %Run{} = run} ->
        persist_run(scope, session, user_message, request, run, attempt_number)

      {:halt, {:cancelled, _turn} = cancelled} ->
        cancelled
    end
  end

  defp runtime_opts(%{} = attrs) do
    [
      validator: attrs.validator,
      max_attempts: strict_max_attempts(attrs.llm_opts),
      before_attempt: fn route, route_opts, plan ->
        before_attempt(route, route_opts, plan, attrs)
      end,
      before_retry: fn ->
        before_retry(attrs)
      end,
      complete_prepared: fn route, route_opts ->
        AttemptRunner.complete_with_capacity(attrs.scope, route, route_opts)
      end
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp strict_max_attempts(llm_opts) when is_list(llm_opts) do
    AttemptRetryPolicy.max_attempts(llm_opts)
  end

  defp strict_max_attempts(_llm_opts), do: nil

  defp before_retry(%{} = attrs) do
    case Map.get(attrs, :workflow_cancel_check) do
      fun when is_function(fun, 1) -> fun.("before_retry")
      fun when is_function(fun, 0) -> fun.()
      _other -> :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp before_attempt(route, route_opts, %AttemptPlan{}, %{} = attrs) do
    prior_attempt_count = :counters.get(attrs.counter, 1)
    runtime_index = prior_attempt_count + 1
    attempt_number = attrs.attempt_number + runtime_index - 1

    with :ok <-
           AttemptRunner.enforce_failed_attempt_count_guard(prior_attempt_count, attrs.llm_opts),
         :ok <- AttemptRunner.check_budget(attrs.scope, route, route_opts),
         {:ok, %Attempt{} = attempt} <-
           AttemptRunner.create_started(
             attrs.scope,
             attrs.session,
             attrs.user_message,
             route,
             attempt_number,
             attrs.grounding_context,
             attrs.retrieval_trace,
             route_opts
           ) do
      :counters.add(attrs.counter, 1, 1)

      {:ok, AttemptRunner.with_attempt_io(route_opts, attempt),
       %{
         attempt: attempt,
         route_opts: route_opts,
         runtime_index: runtime_index
       }}
    end
  end

  defp persist_run(
         scope,
         %Session{} = session,
         %Message{} = user_message,
         %Request{} = request,
         %Run{status: :succeeded, result: %Result{} = winning_result} = run,
         attempt_number
       ) do
    with {:ok, persisted_attempts} <-
           persist_results(scope, session, user_message, request, run, attempt_number),
         %Attempt{} = started_attempt <- List.last(persisted_attempts) do
      failed_attempts = Enum.drop(persisted_attempts, -1)

      {:ok, winning_result.response, started_attempt, failed_attempts}
    else
      {:error, reason} ->
        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: [],
           reason: persistence_error(reason)
         }}

      nil ->
        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: [],
           reason: persistence_error(:missing_started_attempt)
         }}
    end
  end

  defp persist_run(
         scope,
         %Session{} = session,
         %Message{} = user_message,
         %Request{} = request,
         %Run{status: :failed, result: %Result{} = result} = run,
         attempt_number
       ) do
    case persist_results(scope, session, user_message, request, run, attempt_number) do
      {:ok, persisted_attempts} ->
        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: persisted_attempts,
           reason: result.error || LLMError.invalid_response("LLM attempt failed"),
           run: run
         }}

      {:error, reason} ->
        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: [],
           reason: persistence_error(reason)
         }}
    end
  end

  defp persist_results(
         scope,
         %Session{} = session,
         %Message{} = user_message,
         %Request{} = request,
         %Run{} = run,
         attempt_number
       ) do
    run.attempts
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {%Result{} = result, index}, {:ok, persisted} ->
      decision = decision_for_result(run, index)

      case persist_result(
             scope,
             session,
             user_message,
             request,
             result,
             decision,
             attempt_number + index - 1
           ) do
        {:ok, %Attempt{} = attempt} -> {:cont, {:ok, persisted ++ [attempt]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp persist_result(
         scope,
         _session,
         _user_message,
         _request,
         %Result{status: :succeeded} = result,
         decision,
         _attempt_number
       ) do
    with {:ok, %Attempt{} = attempt} <- started_attempt_for_result(scope, result) do
      Attempts.merge_metadata(scope, attempt, metadata_for_result(result, decision))
    end
  end

  defp persist_result(
         scope,
         %Session{} = session,
         %Message{} = user_message,
         %Request{} = request,
         %Result{} = result,
         decision,
         attempt_number
       ) do
    with {:ok, %Attempt{} = started_attempt} <-
           started_attempt_for_result(
             scope,
             session,
             user_message,
             request,
             result,
             attempt_number
           ),
         {:ok, %Attempt{} = failed_attempt} <-
           mark_failed_result(scope, started_attempt, result, decision) do
      {:ok, failed_attempt}
    end
  end

  defp started_attempt_for_result(_scope, %Result{context: %{attempt: %Attempt{} = attempt}}),
    do: {:ok, attempt}

  defp started_attempt_for_result(_scope, %Result{}), do: {:error, :missing_started_attempt}

  defp started_attempt_for_result(
         scope,
         %Session{} = _session,
         %Message{} = _user_message,
         %Request{} = request,
         %Result{context: %{attempt: %Attempt{} = attempt}},
         _attempt_number
       ) do
    _ignored =
      create_context_manifest(scope, attempt, request.metadata["context_manifest"])

    {:ok, attempt}
  end

  defp started_attempt_for_result(
         scope,
         %Session{} = session,
         %Message{} = user_message,
         %Request{} = request,
         %Result{} = result,
         attempt_number
       ) do
    with {:ok, %Attempt{} = attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message.id,
             provider: result.plan.selected_provider || result.plan.provider || "unknown",
             model: result.plan.selected_model || result.plan.model || request.model || "unknown",
             attempt_number: attempt_number,
             input_hash: request.metadata["input_hash"],
             input_message_count: request.metadata["input_message_count"] || 0,
             metadata:
               %{
                 "session_public_id" => session.public_id,
                 "workflow_phase" =>
                   result.plan.workflow_phase || request.metadata["workflow_phase"],
                 "attempt_type" => result.plan.attempt_type,
                 "route_id" => result.plan.route_id,
                 "requested_provider" => result.plan.requested_provider,
                 "requested_model" => result.plan.requested_model,
                 "workflow_contract" => request.metadata["workflow_contract"]
               }
               |> Map.merge(metadata_for_result(result, nil))
           }) do
      _ignored =
        create_context_manifest(scope, attempt, request.metadata["context_manifest"])

      {:ok, attempt}
    end
  end

  defp mark_failed_result(
         scope,
         %Attempt{} = started_attempt,
         %Result{response: %Response{} = response} = result,
         decision
       ) do
    error = result_error(result, decision)

    with {:ok, %Attempt{} = failed_attempt} <-
           Attempts.mark_failed_from_response(scope, started_attempt, error, response) do
      _ignored =
        capture_structured_response(scope, failed_attempt, response,
          contract_failure: error.metadata["contract_failure"]
        )

      {:ok, failed_attempt}
    end
  end

  defp mark_failed_result(
         scope,
         %Attempt{} = started_attempt,
         %Result{} = result,
         decision
       ) do
    Attempts.mark_failed(scope, started_attempt, result_error(result, decision))
  end

  defp result_error(%Result{error: %LLMError{} = error} = result, decision) do
    metadata = metadata_for_result(result, decision)
    %{error | metadata: Map.merge(error.metadata || %{}, metadata)}
  end

  defp result_error(%Result{} = result, decision) do
    LLMError.invalid_response("LLM attempt failed", metadata_for_result(result, decision))
  end

  defp metadata_for_result(%Result{} = result, decision) do
    result.metadata
    |> Map.merge(classification_metadata(result))
    |> Map.merge(decision_metadata(decision))
    |> Map.merge(response_retry_metadata(result))
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp classification_metadata(%Result{
         classification: %ContractFailure{} = classification,
         error: error
       }) do
    error_metadata =
      case error do
        %LLMError{metadata: metadata} when is_map(metadata) -> metadata
        _other -> %{}
      end

    %{
      "contract_failure" => error_metadata["contract_failure"] || classification.failure,
      "failure_category" => classification.category,
      "failure_subcategory" => classification.failure_subcategory,
      "retry_economics" => classification.retry_economics,
      "same_route_retry" => classification.same_route_retry,
      "route_fallback" => classification.route_fallback
    }
  end

  defp classification_metadata(_result), do: %{}

  defp decision_for_result(%Run{} = run, index) do
    result = Enum.at(run.attempts, index - 1)

    if match?(%Result{status: :succeeded}, result) do
      nil
    else
      failure_index =
        run.attempts
        |> Enum.take(index)
        |> Enum.count(&(not match?(%Result{status: :succeeded}, &1)))

      Enum.at(run.decisions, failure_index - 1)
    end
  end

  defp decision_metadata(%{} = decision) do
    decision
    |> Map.drop([
      "llm_response_retry_remaining",
      "phase_retry_index",
      "retry_policy",
      "route_retry_index"
    ])
    |> Map.merge(%{
      "response_retry_decision" => response_retry_decision(decision),
      "terminal_failure_reason" => terminal_failure_reason(decision),
      "ordered_route_fallback_reason" => ordered_route_fallback_reason(decision),
      "ordered_route_exhausted" => ordered_route_exhausted?(decision)
    })
  end

  defp decision_metadata(_decision), do: %{}

  defp response_retry_metadata(%Result{context: %{route_opts: route_opts}})
       when is_list(route_opts) do
    %{
      "llm_response_retry_budget" => AttemptRetryPolicy.response_retry_initial(route_opts),
      "llm_response_retry_remaining" => AttemptRetryPolicy.response_retry_remaining(route_opts),
      "route_retry_budget" => AttemptRetryPolicy.response_retry_initial(route_opts)
    }
  end

  defp response_retry_metadata(_result), do: %{}

  defp response_retry_decision(%{"retry_policy" => "structured_contract_retry"}),
    do: "route_retry"

  defp response_retry_decision(%{"retry_policy" => "ordered_route_fallback"}),
    do: "ordered_route_fallback"

  defp response_retry_decision(%{"retry_policy" => "stop"}),
    do: "terminal_phase_failure"

  defp response_retry_decision(_decision), do: nil

  defp terminal_failure_reason(%{"retry_policy" => "stop", "reason" => reason}), do: reason
  defp terminal_failure_reason(_decision), do: nil

  defp ordered_route_fallback_reason(%{
         "retry_policy" => "ordered_route_fallback",
         "failure" => failure
       }),
       do: failure

  defp ordered_route_fallback_reason(_decision), do: nil

  defp ordered_route_exhausted?(%{"retry_policy" => policy})
       when policy in ["ordered_route_fallback", "stop"],
       do: true

  defp ordered_route_exhausted?(_decision), do: nil

  defp persistence_error(reason) do
    LLMError.invalid_response("Chat LLM attempt persistence failed", %{
      "persistence_error" => inspect(reason)
    })
  end

  defp create_context_manifest(
         %AgenticAssistantPlatformVe.Tenants.Scope{} = scope,
         %Attempt{} = attempt,
         context_manifest
       ) do
    ContextManifests.create_for_attempt(scope, attempt, context_manifest)
  end

  defp create_context_manifest(_scope, _attempt, _context_manifest), do: {:ok, nil}

  defp capture_structured_response(
         %AgenticAssistantPlatformVe.Tenants.Scope{} = scope,
         %Attempt{} = attempt,
         %Response{} = response,
         attrs
       ) do
    StructuredOutputAudits.capture_response(scope, attempt, response, attrs)
  end

  defp capture_structured_response(_scope, _attempt, _response, _attrs), do: {:ok, nil}
end
