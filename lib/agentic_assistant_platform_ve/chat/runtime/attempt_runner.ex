defmodule AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunner do
  @moduledoc """
  Provider attempt execution and audit helpers for chat runtime flows.

  This module centralizes route preparation, budget checks, capacity/pacing,
  fallback execution, and started/failed attempt creation while preserving the
  public `AgenticAssistantPlatformVe.Chat` facade.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.AttemptRetryPolicy
  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.LLM.ConcurrencyLimiter
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.ProviderPacer
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputContract
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def create_started(
        scope,
        %Session{} = session,
        %Message{} = user_message,
        route,
        attempt_number,
        grounding_context,
        retrieval_trace,
        route_opts \\ []
      ) do
    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message.id,
             provider: route.provider_name,
             model: route.model,
             attempt_number: attempt_number,
             input_hash: route.request.metadata["input_hash"],
             input_message_count: route.request.metadata["input_message_count"],
             metadata:
               %{
                 "session_public_id" => session.public_id,
                 "retrieval_trace_public_id" => trace_public_id(retrieval_trace),
                 "tool_round" => route.request.metadata["tool_round"],
                 "workflow_phase" => route.request.metadata["workflow_phase"],
                 "attempt_type" =>
                   attempt_type(route.request.metadata["workflow_phase"], route_opts),
                 "phase_call_index" => Keyword.get(route_opts, :phase_call_index),
                 "phase_retry_index" => phase_retry_index(route_opts),
                 "workflow_contract" => route.request.metadata["workflow_contract"],
                 "context_budget_mode" => route.request.metadata["prompt_budget_mode"],
                 "route_id" => route.request.metadata["route_id"],
                 "requested_provider" => route.provider_name,
                 "requested_model" => route.model
               }
               |> Map.merge(StructuredOutputContract.attempt_metadata(route, route_opts))
               |> Map.merge(grounding_attempt_metadata(grounding_context))
               |> Map.merge(runtime_adoption_metadata(route.request.metadata))
               |> Map.merge(route_candidate_attempt_metadata(route_opts))
               |> Map.merge(retry_attempt_metadata(route_opts))
           }) do
      _ignored =
        create_context_manifest(scope, attempt, route.request.metadata["context_manifest"])

      {:ok, attempt}
    end
  end

  def create_failed_configuration(
        scope,
        session,
        user_message,
        request,
        prompt,
        grounding_context,
        error
      ) do
    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message.id,
             provider: error.metadata["provider"] || "unknown",
             model: request.model || default_llm_model(),
             attempt_number: 1,
             input_hash: prompt.input_hash,
             input_message_count: prompt.input_message_count,
             metadata:
               %{"session_public_id" => session.public_id}
               |> Map.merge(grounding_attempt_metadata(grounding_context))
           }),
         {:ok, failed_attempt} <- Attempts.mark_failed(scope, attempt, error) do
      failed_attempt
    else
      _error -> nil
    end
  end

  def create_failed_route_or_configuration(
        scope,
        session,
        user_message,
        request,
        prompt,
        grounding_context,
        retrieval_trace,
        error
      ) do
    case error.metadata["provider"] do
      provider when is_binary(provider) and provider != "unknown" ->
        nil

      _other ->
        create_failed_configuration(
          scope,
          session,
          user_message,
          request,
          prompt,
          grounding_context,
          error
        )
    end ||
      create_failed_route(
        scope,
        session,
        user_message,
        %{
          provider_name: error.metadata["provider"] || "unknown",
          model: error.metadata["model"] || request.model || default_llm_model(),
          request: request
        },
        grounding_context,
        retrieval_trace,
        error
      )
  end

  def create_failed_route(
        scope,
        session,
        user_message,
        route,
        grounding_context,
        retrieval_trace,
        error
      ) do
    with {:ok, attempt} <-
           create_started(
             scope,
             session,
             user_message,
             route,
             1,
             grounding_context,
             retrieval_trace
           ),
         {:ok, failed_attempt} <- Attempts.mark_failed(scope, attempt, error) do
      failed_attempt
    else
      _error -> nil
    end
  end

  def check_budget(_scope, %{provider_name: provider}, _llm_opts) when provider != "openrouter",
    do: :ok

  def check_budget(%RuntimeScope{}, _route, _llm_opts), do: :ok

  def check_budget(%Scope{} = scope, route, llm_opts) do
    case BudgetPolicy.check(scope, route.request, openrouter_models(route, llm_opts), llm_opts) do
      :ok ->
        :ok

      {:error, %LLMError{} = error} ->
        {:error,
         %{
           error
           | metadata:
               error.metadata
               |> Map.put("provider", route.provider_name)
               |> Map.put("model", route.model)
         }}
    end
  end

  def complete_phase(%{
        scope: scope,
        session: %Session{} = session,
        user_message: %Message{} = user_message,
        request: request,
        llm_opts: llm_opts,
        grounding_context: grounding_context,
        retrieval_trace: retrieval_trace,
        attempt_number: attempt_number
      }) do
    with {:ok, candidates} <- route_candidates(request, llm_opts) do
      do_complete_phase(
        candidates,
        scope,
        session,
        user_message,
        grounding_context,
        retrieval_trace,
        attempt_number,
        []
      )
    end
  end

  defp do_complete_phase(
         [{route, route_opts} | rest],
         scope,
         session,
         user_message,
         grounding_context,
         retrieval_trace,
         attempt_number,
         failed_attempts
       ) do
    with :ok <- check_budget(scope, route, route_opts),
         {:ok, started_attempt} <-
           create_started(
             scope,
             session,
             user_message,
             route,
             attempt_number,
             grounding_context,
             retrieval_trace,
             route_opts
           ) do
      route_opts = with_attempt_io(route_opts, started_attempt)

      case complete_with_capacity(scope, route, route_opts) do
        {:ok, response} ->
          {:ok, response, started_attempt, failed_attempts}

        {:error, %LLMError{} = error} ->
          error = enrich_route_error(route_opts, error, rest)
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          if ordered_route_fallbackable_error?(error, rest) do
            do_complete_phase(
              ordered_route_fallback_candidates(rest, error),
              scope,
              session,
              user_message,
              grounding_context,
              retrieval_trace,
              attempt_number + 1,
              failed_attempts ++ [failed_attempt]
            )
          else
            {:error,
             %{
               session: session,
               user_message: user_message,
               attempts: failed_attempts ++ [failed_attempt],
               reason: error
             }}
          end
      end
    else
      {:error, %LLMError{} = error} ->
        if fallbackable_route_error?(error) and rest != [] do
          do_complete_phase(
            rest,
            scope,
            session,
            user_message,
            grounding_context,
            retrieval_trace,
            attempt_number,
            failed_attempts
          )
        else
          {:error,
           %{
             session: session,
             user_message: user_message,
             attempts: failed_attempts,
             reason: error
           }}
        end
    end
  end

  def route_candidates(request, llm_opts) do
    case Keyword.get(llm_opts, :route_ids, []) do
      route_ids when is_list(route_ids) and route_ids != [] ->
        with {:ok, candidate_attrs} <-
               RouteCatalog.route_candidate_attrs(route_ids,
                 daily_attempt_limit: Keyword.get(llm_opts, :live_qa_daily_attempt_limit),
                 openrouter_provider_strategy:
                   Keyword.get(llm_opts, :openrouter_provider_strategy)
               ) do
          route_count = length(candidate_attrs)

          candidate_attrs
          |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, candidates} ->
            route_request =
              %{
                request
                | model: attrs.model,
                  metadata:
                    request.metadata
                    |> Map.put("route_id", attrs.route_id)
                    |> Map.put("route_candidate_id", attrs.candidate_id)
                    |> Map.put("route_candidate_index", attrs.candidate_index)
                    |> Map.put("route_candidate_role", attrs.candidate_role)
              }

            route_opts =
              llm_opts
              |> merge_route_opts(attrs.llm_opts)
              |> Keyword.put(:ordered_route_index, attrs.candidate_index)
              |> Keyword.put(:ordered_route_count, route_count)

            case LLM.prepare(route_request, route_opts) do
              {:ok, route} -> {:cont, {:ok, candidates ++ [{route, route_opts}]}}
              {:error, error} -> {:halt, {:error, error}}
            end
          end)
        end

      _other ->
        case LLM.prepare(request, llm_opts) do
          {:ok, route} -> {:ok, [{route, llm_opts}]}
          {:error, error} -> {:error, error}
        end
    end
  end

  def complete_with_capacity(%Scope{} = scope, %{provider_name: provider} = route, llm_opts)
      when provider == "openrouter" do
    ConcurrencyLimiter.with_permit(scope, llm_opts, fn ->
      ProviderPacer.with_pacing(scope, route, llm_opts, fn ->
        complete_prepared_with_timeout_guard(route, llm_opts)
      end)
    end)
  end

  def complete_with_capacity(_scope, route, llm_opts), do: LLM.complete_prepared(route, llm_opts)

  defp create_context_manifest(%Scope{} = scope, %Attempt{} = attempt, context_manifest) do
    ContextManifests.create_for_attempt(scope, attempt, context_manifest)
  end

  defp create_context_manifest(_scope, _attempt, _context_manifest), do: {:ok, nil}

  def with_attempt_io(llm_opts, %Attempt{} = attempt) when is_list(llm_opts),
    do: Keyword.put(llm_opts, :llm_attempt, attempt)

  def with_attempt_io(llm_opts, _attempt), do: llm_opts

  def enforce_failed_attempt_count_guard(prior_attempt_count, llm_opts)
      when is_integer(prior_attempt_count) and is_list(llm_opts) do
    limit = failed_attempt_count_limit(llm_opts)

    if prior_attempt_count >= limit do
      {:error,
       LLMError.budget_exceeded("LLM failed-attempt guardrail exceeded", %{
         "contract_failure" => "failed_attempt_guardrail_exceeded",
         "failure_category" => "retry_economics",
         "retry_economics" => "failed_attempt_count_guard",
         "failed_attempt_count" => prior_attempt_count,
         "max_failed_attempts" => limit,
         "response_retry_decision" => "terminal_phase_failure",
         "terminal_failure_reason" => "failed_attempt_guardrail_exceeded"
       })}
    else
      :ok
    end
  end

  def enforce_failed_attempt_count_guard(_prior_attempt_count, _llm_opts), do: :ok

  def failed_attempt_count_limit(llm_opts) when is_list(llm_opts) do
    case Keyword.get(llm_opts, :max_failed_phase_attempts) ||
           Keyword.get(llm_opts, :failed_attempt_count_limit) do
      value when is_integer(value) and value > 0 -> min(value, 12)
      value when is_binary(value) -> parse_failed_attempt_count_limit(value, llm_opts)
      _other -> AttemptRetryPolicy.max_attempts(llm_opts)
    end
  end

  def failed_attempt_count_limit(_llm_opts), do: 2

  defp complete_prepared_with_timeout_guard(route, llm_opts) do
    case provider_call_timeout_ms(route.provider_name, llm_opts) do
      timeout_ms when is_integer(timeout_ms) and timeout_ms > 0 ->
        task = Task.async(fn -> LLM.complete_prepared(route, llm_opts) end)

        case Task.yield(task, timeout_ms) || Task.shutdown(task, :brutal_kill) do
          {:ok, result} ->
            result

          {:exit, reason} ->
            {:error,
             LLMError.provider_unavailable("Provider call crashed", %{
               "provider" => route.provider_name,
               "model" => route.model,
               "timeout_layer" => "provider_call_guard",
               "reason" => safe_task_reason(reason)
             })}

          nil ->
            {:error,
             LLMError.timeout("#{route.provider_name} request exceeded backend timeout", %{
               "provider" => route.provider_name,
               "model" => route.model,
               "timeout_layer" => "provider_call_guard",
               "configured_timeout_ms" => timeout_ms
             })}
        end

      _other ->
        LLM.complete_prepared(route, llm_opts)
    end
  end

  defp provider_call_timeout_ms(provider, llm_opts) when is_list(llm_opts) do
    case Keyword.fetch(llm_opts, :provider_call_timeout_ms) do
      {:ok, timeout_ms} when is_integer(timeout_ms) ->
        clamp_explicit_provider_timeout_ms(timeout_ms)

      _other ->
        if Keyword.has_key?(llm_opts, :provider_module) do
          nil
        else
          llm_opts
          |> Keyword.get(:timeout)
          |> configured_or_default_provider_timeout(provider)
          |> clamp_provider_timeout_ms()
        end
    end
  end

  defp provider_call_timeout_ms(_provider, _llm_opts), do: nil

  defp parse_failed_attempt_count_limit(value, llm_opts) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} when integer > 0 -> min(integer, 12)
      _other -> AttemptRetryPolicy.max_attempts(llm_opts)
    end
  end

  defp configured_or_default_provider_timeout(timeout, _provider)
       when is_integer(timeout) and timeout > 0,
       do: timeout

  defp configured_or_default_provider_timeout(_timeout, provider) do
    case provider do
      "openrouter" -> configured_openrouter_timeout_ms()
      _other -> nil
    end
  end

  defp configured_openrouter_timeout_ms do
    config = openrouter_config()

    config
    |> Keyword.get(:completion_timeout)
    |> Kernel.||(Keyword.get(config, :stream_timeout))
    |> Kernel.||(Keyword.get(config, :timeout))
    |> Kernel.||(45_000)
  end

  defp clamp_provider_timeout_ms(timeout_ms) when is_integer(timeout_ms) and timeout_ms > 0 do
    timeout_ms
    |> min(widget_turn_provider_timeout_ceiling_ms())
    |> max(5_000)
  end

  defp clamp_provider_timeout_ms(_timeout_ms), do: nil

  defp clamp_explicit_provider_timeout_ms(timeout_ms)
       when is_integer(timeout_ms) and timeout_ms > 0 do
    min(timeout_ms, widget_turn_provider_timeout_ceiling_ms())
  end

  defp clamp_explicit_provider_timeout_ms(_timeout_ms), do: nil

  defp widget_turn_provider_timeout_ceiling_ms do
    deadline_ms =
      :agentic_assistant_platform_ve
      |> Application.get_env(:chat, [])
      |> Keyword.get(:widget_turn_deadline_ms, 110_000)

    max(deadline_ms - 10_000, 5_000)
  end

  defp openrouter_config do
    :agentic_assistant_platform_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
  end

  defp safe_task_reason(reason), do: reason |> inspect() |> String.slice(0, 160)

  def stream_with_capacity(%Scope{} = scope, %{provider_name: provider} = route, llm_opts)
      when provider == "openrouter" do
    case ConcurrencyLimiter.acquire(scope, llm_opts) do
      {:ok, ref} ->
        with {:ok, pacing_metadata, wait_ms} <- ProviderPacer.reserve(scope, route, llm_opts) do
          if wait_ms > 0, do: Process.sleep(wait_ms)

          case LLM.stream_prepared(route, llm_opts) do
            {:ok, stream} ->
              stream =
                stream
                |> merge_pacing_on_terminal_event(scope, route, llm_opts, pacing_metadata)
                |> release_capacity_on_terminal_event(ref, llm_opts)

              {:ok, stream}

            {:error, error} ->
              ConcurrencyLimiter.release(ref, llm_opts)

              {:error, error}
              |> ProviderPacer.apply_rate_limit_cooldown(scope, route, llm_opts)
              |> ProviderPacer.merge_result_metadata(pacing_metadata)
          end
        else
          {:error, error} ->
            ConcurrencyLimiter.release(ref, llm_opts)
            {:error, error}
        end

      {:error, %LLMError{} = error} ->
        {:error, error}
    end
  end

  def stream_with_capacity(_scope, route, llm_opts), do: LLM.stream_prepared(route, llm_opts)

  def fallbackable_route_error?(%LLMError{type: type}),
    do:
      type in [
        :timeout,
        :rate_limited,
        :temporary_unavailable,
        :provider_unavailable,
        :capacity_limited
      ]

  def fallbackable_route_error?(_error), do: false

  defp ordered_route_fallbackable_error?(%LLMError{} = error, remaining_candidates),
    do: remaining_candidates != [] and fallbackable_route_error?(error)

  defp enrich_route_error(route_opts, %LLMError{} = error, remaining_candidates) do
    decision = response_retry_decision(error, remaining_candidates)

    %{
      error
      | metadata:
          error.metadata
          |> Map.put("response_retry_decision", decision)
          |> Map.merge(route_local_error_metadata(route_opts, decision, error))
    }
  end

  defp response_retry_decision(%LLMError{} = error, remaining_candidates),
    do:
      if(ordered_route_fallbackable_error?(error, remaining_candidates),
        do: "ordered_route_fallback",
        else: "terminal_phase_failure"
      )

  defp route_local_error_metadata(route_opts, decision, %LLMError{} = error) do
    %{
      "route_candidate_id" => Keyword.get(route_opts, :route_candidate_id),
      "route_candidate_role" => Keyword.get(route_opts, :route_candidate_role),
      "route_candidate_index" => Keyword.get(route_opts, :route_candidate_index),
      "ordered_route_index" => Keyword.get(route_opts, :ordered_route_index),
      "ordered_route_count" => Keyword.get(route_opts, :ordered_route_count),
      "ordered_route_exhausted" =>
        decision in ["ordered_route_fallback", "terminal_phase_failure"],
      "ordered_route_fallback_reason" => ordered_route_fallback_reason(decision, error),
      "terminal_failure_reason" => terminal_failure_reason(decision, error)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp ordered_route_fallback_reason("ordered_route_fallback", %LLMError{} = error) do
    error.metadata["contract_failure"] || Atom.to_string(error.type)
  end

  defp ordered_route_fallback_reason(_decision, _error), do: nil

  defp terminal_failure_reason("terminal_phase_failure", %LLMError{} = error) do
    error.metadata["contract_failure"] || Atom.to_string(error.type)
  end

  defp terminal_failure_reason(_decision, _error), do: nil

  defp ordered_route_fallback_candidates(candidates, %LLMError{} = error) do
    fallback_reason = ordered_route_fallback_reason("ordered_route_fallback", error)

    Enum.map(candidates, fn {route, route_opts} ->
      route_opts =
        route_opts
        |> Keyword.put(:retry_policy, "ordered_route_fallback")
        |> maybe_put_opt(:ordered_route_fallback_reason, fallback_reason)
        |> maybe_put_opt(:reasoning_preserved, error.metadata["reasoning_preserved"])

      {route, route_opts}
    end)
  end

  defp merge_route_opts(base_opts, route_opts) do
    base_opts
    |> Keyword.merge(route_opts)
    |> Keyword.put(:route_ids, Keyword.get(base_opts, :route_ids, []))
    |> maybe_keep_opt(base_opts, :reasoning_policy)
    |> maybe_keep_opt(base_opts, :reasoning_effort_overrides)
    |> maybe_keep_opt(base_opts, :final_answer_reasoning_min_effort)
    |> maybe_keep_opt(base_opts, :final_answer_reasoning_max_effort)
    |> maybe_keep_opt(base_opts, :openrouter_provider_strategy)
    |> maybe_keep_opt(base_opts, :workflow_contract)
    |> maybe_keep_opt(base_opts, :tools_enabled)
    |> maybe_keep_opt(base_opts, :max_tool_rounds)
    |> maybe_keep_opt(base_opts, :native_tool_orchestration)
    |> maybe_keep_opt(base_opts, :max_native_tool_rounds)
    |> maybe_keep_opt(base_opts, :tool_choice)
    |> maybe_keep_opt(base_opts, :allow_tool_choice_without_tools)
    |> maybe_keep_opt(base_opts, :structured_outputs)
    |> maybe_keep_opt(base_opts, :parallel_tool_calls)
    |> maybe_keep_opt(base_opts, :live_facts_enabled)
    |> maybe_keep_opt(base_opts, :on_tool_progress)
  end

  defp maybe_keep_opt(opts, source_opts, key) do
    case Keyword.fetch(source_opts, key) do
      {:ok, value} -> Keyword.put(opts, key, value)
      :error -> opts
    end
  end

  defp maybe_put_opt(opts, _key, nil), do: opts
  defp maybe_put_opt(opts, key, value), do: Keyword.put(opts, key, value)

  defp merge_pacing_on_terminal_event(stream, scope, route, llm_opts, pacing_metadata) do
    Stream.map(stream, fn
      %StreamEvent{type: :completed, response: %Response{} = response} = event ->
        {:ok, response} = ProviderPacer.merge_result_metadata({:ok, response}, pacing_metadata)
        %{event | response: response}

      %StreamEvent{type: :failed, error: %LLMError{} = error} = event ->
        {:error, error} =
          {:error, error}
          |> ProviderPacer.apply_rate_limit_cooldown(scope, route, llm_opts)
          |> ProviderPacer.merge_result_metadata(pacing_metadata)

        %{event | error: error}

      event ->
        event
    end)
  end

  defp release_capacity_on_terminal_event(stream, ref, llm_opts) do
    Stream.transform(
      stream,
      ref,
      fn
        %StreamEvent{type: type} = event, ref when type in [:completed, :failed] ->
          ConcurrencyLimiter.release(ref, llm_opts)
          {[event], nil}

        event, ref ->
          {[event], ref}
      end,
      fn
        nil -> :ok
        ref -> ConcurrencyLimiter.release(ref, llm_opts)
      end
    )
  end

  defp grounding_attempt_metadata(nil), do: %{}

  defp grounding_attempt_metadata(%RAGContext{} = context) do
    %{
      "retrieval_mode" => context.retrieval_mode,
      "citation_count" => length(context.citations),
      "live_facts_status" => context.live_facts_status,
      "retrieval_trace_public_id" => context.trace_public_id
    }
    |> Map.merge(server_tool_attempt_metadata(context.metadata))
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp server_tool_attempt_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.take(["server_tool_names", "server_tool_result_count", "server_tool_failed_count"])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] end)
    |> Map.new()
  end

  defp server_tool_attempt_metadata(_metadata), do: %{}

  defp runtime_adoption_metadata(metadata) when is_map(metadata),
    do: AdoptionMetadata.project(metadata)

  defp runtime_adoption_metadata(_metadata), do: %{}

  defp route_candidate_attempt_metadata(route_opts) do
    %{
      "route_candidate_id" => Keyword.get(route_opts, :route_candidate_id),
      "route_candidate_index" => Keyword.get(route_opts, :route_candidate_index),
      "route_candidate_role" => Keyword.get(route_opts, :route_candidate_role),
      "route_candidate_models" => Keyword.get(route_opts, :route_candidate_models),
      "route_candidate_provider_strategy" =>
        Keyword.get(route_opts, :route_candidate_provider_strategy),
      "ordered_route_index" => Keyword.get(route_opts, :ordered_route_index),
      "ordered_route_count" => Keyword.get(route_opts, :ordered_route_count),
      "ordered_route_fallback_reason" => Keyword.get(route_opts, :ordered_route_fallback_reason),
      "reasoning_preserved" => Keyword.get(route_opts, :reasoning_preserved)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp retry_attempt_metadata(route_opts) do
    case Keyword.get(route_opts, :retry_policy) do
      policy when is_binary(policy) and policy != "" ->
        %{"retry_policy" => policy, "retry_attempt" => true}

      _other ->
        %{}
    end
  end

  defp attempt_type(workflow_phase, route_opts) do
    case Keyword.get(route_opts, :attempt_type) || workflow_phase do
      "answer" -> "final_answer"
      :answer -> "final_answer"
      value when is_atom(value) -> Atom.to_string(value)
      value when is_binary(value) -> value
      _value -> nil
    end
  end

  defp phase_retry_index(route_opts) do
    case Keyword.get(route_opts, :phase_retry_index) do
      value when is_integer(value) and value >= 0 -> value
      _value -> if Keyword.get(route_opts, :retry_policy), do: 1, else: 0
    end
  end

  defp trace_public_id(%RetrievalTrace{} = trace), do: trace.public_id
  defp trace_public_id(_trace), do: nil

  defp openrouter_models(route, llm_opts) do
    llm_opts[:models] ||
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:models, [route.model])
  end

  defp default_llm_model do
    :agentic_assistant_platform_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:default_model, "unknown")
  end
end
