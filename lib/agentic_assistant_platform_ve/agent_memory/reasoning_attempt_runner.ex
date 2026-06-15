defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunner do
  @moduledoc """
  Persists AgentMemory LLM runtime attempts as reasoning attempt audit records.

  `LLM.AttemptRuntime` owns provider execution, response contract validation,
  bounded same-route retry, and ordered-route fallback. This adapter keeps
  AgentMemory persistence tenant/session-scoped and records one
  `ReasoningAttempt` per runtime try without storing raw prompts, messages, or
  provider bodies.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Run
  alias AgenticAssistantPlatformVe.LLM.ContractFailure
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @doc """
  Executes a bounded LLM runtime and persists safe reasoning attempt records.

  Options:

  - `:attempt_attrs` - base attributes for every persisted reasoning attempt.
  - `:validator` - response parser callback passed to `LLM.AttemptRuntime`.
  - `:success_metadata` - map or one-arity function merged on final success.
  - `:persist_success?` - when false, leaves the final success attempt started
    so callers can mark it succeeded inside their own transaction.
  """
  def complete(
        %Scope{} = scope,
        %MemorySession{} = memory_session,
        %Request{} = request,
        llm_opts,
        opts \\ []
      )
      when is_list(llm_opts) and is_list(opts) do
    attempt_attrs = opts |> Keyword.get(:attempt_attrs, %{}) |> Map.new()
    runtime_opts = runtime_opts(attempt_attrs, opts, llm_opts)

    case AttemptRuntime.complete_with_retries(request, llm_opts, runtime_opts) do
      {:ok, %Run{} = run} ->
        persist_run(scope, memory_session, run, attempt_attrs, opts)

      {:error, %Run{} = run} ->
        persist_run(scope, memory_session, run, attempt_attrs, opts)
    end
  end

  defp persist_run(
         %Scope{} = scope,
         %MemorySession{} = memory_session,
         %Run{} = run,
         attempt_attrs,
         opts
       ) do
    persist_success? = Keyword.get(opts, :persist_success?, true)
    success_metadata = Keyword.get(opts, :success_metadata, %{})

    run.attempts
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {%Result{} = result, index}, {:ok, persisted} ->
      decision = decision_for_result(run, index)
      attrs = attrs_for_result(attempt_attrs, result, run, decision, index)

      with {:ok, started} <- ReasoningAttempts.create_started(scope, memory_session, attrs),
           {:ok, persisted_attempt} <-
             persist_result(scope, started, result, success_metadata, persist_success?) do
        {:cont, {:ok, persisted ++ [persisted_attempt]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, persisted_attempts} ->
        finish(run, persisted_attempts)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp persist_result(
         scope,
         %ReasoningAttempt{} = attempt,
         %Result{status: :succeeded, response: %Response{} = response, normalized: output} =
           result,
         success_metadata,
         true
       ) do
    metadata = success_metadata(success_metadata, output)

    ReasoningAttempts.mark_succeeded(scope, attempt, response, output, %{
      metadata: Map.merge(result.metadata, metadata)
    })
  end

  defp persist_result(
         _scope,
         %ReasoningAttempt{} = attempt,
         %Result{status: :succeeded},
         _success_metadata,
         false
       ),
       do: {:ok, attempt}

  defp persist_result(scope, %ReasoningAttempt{} = attempt, %Result{} = result, _metadata, _flag) do
    error = result.error || LLMError.invalid_response("LLM attempt failed")

    ReasoningAttempts.mark_failed(scope, attempt, error,
      metadata: Map.merge(result.metadata, classification_metadata(result))
    )
  end

  defp finish(%Run{status: :succeeded, result: %Result{} = result} = run, persisted_attempts) do
    {:ok,
     %{
       attempt: List.last(persisted_attempts),
       attempts: persisted_attempts,
       response: result.response,
       output: result.normalized,
       run: run
     }}
  end

  defp finish(%Run{status: :failed, result: %Result{} = result} = run, persisted_attempts) do
    {:error,
     %{
       attempts: persisted_attempts,
       reason: result.error || LLMError.invalid_response("LLM attempt failed"),
       run: run
     }}
  end

  defp runtime_opts(attempt_attrs, opts, llm_opts) do
    attempt_attrs
    |> Map.take([:attempt_type, :schema_name, :schema_version, :schema_hash])
    |> Map.to_list()
    |> Keyword.merge(
      [
        validator: Keyword.get(opts, :validator),
        max_attempts: Keyword.get(opts, :max_attempts) || Keyword.get(llm_opts, :max_attempts)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    )
  end

  defp attrs_for_result(attempt_attrs, %Result{} = result, %Run{} = run, decision, index) do
    plan = result.plan

    metadata =
      attempt_attrs
      |> Map.get(:metadata, %{})
      |> Map.merge(result.metadata)
      |> Map.merge(classification_metadata(result))
      |> Map.merge(decision_metadata(decision))
      |> Map.merge(%{
        "attempt_runtime_status" => Atom.to_string(result.status),
        "attempt_runtime_index" => index,
        "attempt_runtime_attempt_count" => length(run.attempts),
        "response_retry_decision" => response_retry_decision(decision)
      })

    attempt_attrs
    |> Map.drop([:metadata])
    |> Map.merge(%{
      provider: plan.selected_provider || plan.provider,
      model: plan.selected_model || plan.model,
      metadata: metadata
    })
  end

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

  defp decision_metadata(%{} = decision), do: decision
  defp decision_metadata(_decision), do: %{}

  defp classification_metadata(%Result{
         status: :contract_error,
         classification: %ContractFailure{} = classification
       }),
       do: contract_failure_metadata(classification)

  defp classification_metadata(%Result{
         error: %LLMError{} = error,
         classification: %ContractFailure{} = classification
       }) do
    if ContractFailure.structured_contract_failure?(error) do
      contract_failure_metadata(classification)
    else
      %{}
    end
  end

  defp classification_metadata(_result), do: %{}

  defp contract_failure_metadata(%ContractFailure{} = classification) do
    %{
      "contract_failure" => classification.failure,
      "failure_category" => classification.category
    }
  end

  defp response_retry_decision(%{"retry_policy" => "structured_contract_retry"}),
    do: "route_retry"

  defp response_retry_decision(%{"retry_policy" => "ordered_route_fallback"}),
    do: "ordered_route_fallback"

  defp response_retry_decision(%{"retry_policy" => "stop"}),
    do: "terminal_phase_failure"

  defp response_retry_decision(_decision), do: nil

  defp success_metadata(fun, output) when is_function(fun, 1), do: fun.(output)
  defp success_metadata(%{} = metadata, _output), do: metadata
  defp success_metadata(_metadata, _output), do: %{}
end
