defmodule ChatbotHubVe.Chat.Runtime.AttemptRunner do
  @moduledoc """
  Provider attempt execution and audit helpers for chat runtime flows.

  This module centralizes route preparation, budget checks, capacity/pacing,
  fallback execution, and started/failed attempt creation while preserving the
  public `ChatbotHubVe.Chat` facade.
  """

  alias ChatbotHubVe.Chat.ContextManifests
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.LLM.ConcurrencyLimiter
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.ProviderPacer
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.StructuredOutputContract
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.Tenants.Scope

  @retryable_structured_contract_failures ~w(
    answer_text_required
    blank_answer_text
    invalid_evidence_gap
    invalid_answer_text
    invalid_shape
    invalid_json
    missing_required_fields
    missing_message_content
    invalid_presentation_contract
    invalid_selected_products
    query_required
    structured_output_truncated_no_content
    tool_objective_required
    unexpected_final_tool_calls
  )

  def create_started(
        %Scope{} = scope,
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
               |> Map.merge(route_candidate_attempt_metadata(route_opts))
               |> Map.merge(ResponseRetryBudget.metadata(route_opts))
               |> Map.merge(retry_attempt_metadata(route_opts))
           }) do
      _ignored =
        ContextManifests.create_for_attempt(
          scope,
          attempt,
          route.request.metadata["context_manifest"]
        )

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

  def create_compaction_started(
        %Scope{} = scope,
        %Session{} = session,
        user_message,
        route,
        attempt_number,
        policy,
        compact_request
      ) do
    request = route.request

    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message && user_message.id,
             provider: route.provider_name,
             model: route.model,
             attempt_number: attempt_number,
             input_hash: request.metadata["input_hash"],
             input_message_count: request.metadata["input_message_count"],
             metadata: %{
               "session_public_id" => session.public_id,
               "workflow_phase" => "compaction",
               "workflow_contract" => request.metadata["workflow_contract"],
               "context_budget_mode" => request.metadata["prompt_budget_mode"],
               "route_id" => request.metadata["route_id"],
               "summary_contract_version" => SessionSummaryContract.version(),
               "summary_target_tokens" => policy.summary_target_tokens,
               "summary_max_tokens" => policy.summary_max_tokens,
               "source_message_count" => compact_request.source_message_count,
               "source_token_estimate" => compact_request.source_token_estimate,
               "source_start_sequence" => compact_request.source_start_sequence,
               "source_end_sequence" => compact_request.source_end_sequence
             }
           }) do
      _ignored =
        ContextManifests.create_for_attempt(
          scope,
          attempt,
          route.request.metadata["context_manifest"]
        )

      {:ok, attempt}
    end
  end

  def check_budget(_scope, %{provider_name: provider}, _llm_opts) when provider != "openrouter",
    do: :ok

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

  def complete_phase_with_fallback(
        scope,
        session,
        user_message,
        request,
        llm_opts,
        grounding_context,
        retrieval_trace,
        attempt_number
      ) do
    with {:ok, candidates} <- route_candidates(request, llm_opts) do
      do_complete_phase_with_fallback(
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

  def complete_phase(%{
        scope: %Scope{} = scope,
        session: %Session{} = session,
        user_message: %Message{} = user_message,
        request: request,
        llm_opts: llm_opts,
        grounding_context: grounding_context,
        retrieval_trace: retrieval_trace,
        attempt_number: attempt_number
      }) do
    complete_phase_with_fallback(
      scope,
      session,
      user_message,
      request,
      llm_opts,
      grounding_context,
      retrieval_trace,
      attempt_number
    )
  end

  defp do_complete_phase_with_fallback(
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
          error = enrich_response_shape_error(route, route_opts, error, rest)
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          cond do
            retryable_structured_contract_failure?(route, route_opts, error) ->
              complete_structured_contract_retry(
                route,
                route_opts,
                scope,
                session,
                user_message,
                grounding_context,
                retrieval_trace,
                attempt_number + 1,
                failed_attempts ++ [failed_attempt],
                rest
              )

            ordered_route_fallbackable_error?(route, error, rest) ->
              do_complete_phase_with_fallback(
                ordered_route_fallback_candidates(rest, error),
                scope,
                session,
                user_message,
                grounding_context,
                retrieval_trace,
                attempt_number + 1,
                failed_attempts ++ [failed_attempt]
              )

            true ->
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
          do_complete_phase_with_fallback(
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

  defp complete_structured_contract_retry(
         route,
         route_opts,
         scope,
         session,
         user_message,
         grounding_context,
         retrieval_trace,
         attempt_number,
         failed_attempts,
         remaining_candidates
       ) do
    route_opts =
      route_opts
      |> ResponseRetryBudget.consume()
      |> Keyword.put(:structured_contract_retry, true)
      |> Keyword.put(:retry_policy, "structured_contract_retry")
      |> Keyword.put(:phase_retry_index, retry_index(route_opts))
      |> Keyword.put(:route_retry_index, route_retry_index(route_opts) + 1)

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
          error = enrich_response_shape_error(route, route_opts, error, remaining_candidates)
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)
          failed_attempts = failed_attempts ++ [failed_attempt]

          if ordered_route_fallbackable_error?(route, error, remaining_candidates) do
            do_complete_phase_with_fallback(
              ordered_route_fallback_candidates(remaining_candidates, error),
              scope,
              session,
              user_message,
              grounding_context,
              retrieval_trace,
              attempt_number + 1,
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
    else
      {:error, %LLMError{} = error} ->
        if ordered_route_fallbackable_error?(route, error, remaining_candidates) do
          do_complete_phase_with_fallback(
            ordered_route_fallback_candidates(remaining_candidates, error),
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
                 openrouter_model_fallbacks: Keyword.get(llm_opts, :openrouter_model_fallbacks),
                 openrouter_provider_strategy:
                   Keyword.get(llm_opts, :openrouter_provider_strategy),
                 openrouter_fallback_provider_strategy:
                   Keyword.get(llm_opts, :openrouter_fallback_provider_strategy)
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
              |> Keyword.put_new(:route_retry_index, 0)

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
      when provider in ["openrouter", "cerebras"] do
    ConcurrencyLimiter.with_permit(scope, llm_opts, fn ->
      ProviderPacer.with_pacing(scope, route, llm_opts, fn ->
        complete_prepared_with_timeout_guard(route, llm_opts)
      end)
    end)
  end

  def complete_with_capacity(_scope, route, llm_opts), do: LLM.complete_prepared(route, llm_opts)

  def with_attempt_io(llm_opts, %Attempt{} = attempt) when is_list(llm_opts),
    do: Keyword.put(llm_opts, :llm_attempt, attempt)

  def with_attempt_io(llm_opts, _attempt), do: llm_opts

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

  defp configured_or_default_provider_timeout(timeout, _provider)
       when is_integer(timeout) and timeout > 0,
       do: timeout

  defp configured_or_default_provider_timeout(_timeout, provider) do
    case provider do
      "openrouter" -> configured_openrouter_timeout_ms()
      "cerebras" -> configured_cerebras_timeout_ms()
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

  defp configured_cerebras_timeout_ms do
    config = cerebras_config()

    config
    |> Keyword.get(:completion_timeout)
    |> Kernel.||(Keyword.get(config, :timeout))
    |> Kernel.||(90_000)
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
      :chatbot_hub_ve
      |> Application.get_env(:chat, [])
      |> Keyword.get(:widget_turn_deadline_ms, 110_000)

    max(deadline_ms - 10_000, 5_000)
  end

  defp openrouter_config do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
  end

  defp cerebras_config do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:cerebras, [])
  end

  defp safe_task_reason(reason), do: reason |> inspect() |> String.slice(0, 160)

  def stream_with_capacity(%Scope{} = scope, %{provider_name: provider} = route, llm_opts)
      when provider in ["openrouter", "cerebras"] do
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

  defp retryable_structured_contract_failure?(route, route_opts, %LLMError{} = error) do
    Keyword.get(route_opts, :structured_contract_retry) != true and
      ResponseRetryBudget.allowed?(route_opts) and
      retryable_structured_contract_error?(route, error)
  end

  defp retryable_structured_contract_failure?(_route, _route_opts, _error), do: false

  defp ordered_route_fallbackable_error?(route, %LLMError{} = error, remaining_candidates) do
    remaining_candidates != [] and
      (fallbackable_route_error?(error) or retryable_structured_contract_error?(route, error))
  end

  defp ordered_route_fallbackable_error?(_route, _error, _remaining_candidates), do: false

  defp retryable_structured_contract_error?(
         %{request: request},
         %LLMError{
           type: :invalid_response,
           metadata: %{"contract_failure" => contract_failure} = metadata
         }
       )
       when contract_failure in @retryable_structured_contract_failures do
    metadata["message_refusal_present"] not in [true, "true"] and
      StructuredOutputContract.structured_response_format?(request.metadata["response_format"])
  end

  defp retryable_structured_contract_error?(_route, _error), do: false

  defp enrich_response_shape_error(
         %{provider_name: "openrouter"} = route,
         route_opts,
         %LLMError{type: :invalid_response, metadata: metadata} = error,
         remaining_candidates
       ) do
    if metadata["contract_failure"] in @retryable_structured_contract_failures do
      decision = response_retry_decision(route, route_opts, error, remaining_candidates)

      %{
        error
        | metadata:
            metadata
            |> Map.put("reasoning_preserved", true)
            |> Map.put("response_retry_decision", decision)
            |> Map.merge(route_local_error_metadata(route_opts, decision, error))
      }
    else
      enrich_route_error(route, route_opts, error, remaining_candidates)
    end
  end

  defp enrich_response_shape_error(
         route,
         route_opts,
         %LLMError{} = error,
         remaining_candidates
       ),
       do: enrich_route_error(route, route_opts, error, remaining_candidates)

  defp enrich_route_error(route, route_opts, %LLMError{} = error, remaining_candidates) do
    decision = response_retry_decision(route, route_opts, error, remaining_candidates)

    %{
      error
      | metadata:
          error.metadata
          |> Map.put("response_retry_decision", decision)
          |> Map.merge(route_local_error_metadata(route_opts, decision, error))
    }
  end

  defp response_retry_decision(route, route_opts, %LLMError{} = error, remaining_candidates) do
    cond do
      retryable_structured_contract_failure?(route, route_opts, error) ->
        "route_retry"

      ordered_route_fallbackable_error?(route, error, remaining_candidates) ->
        "ordered_route_fallback"

      true ->
        "terminal_phase_failure"
    end
  end

  defp route_local_error_metadata(route_opts, decision, %LLMError{} = error) do
    %{
      "route_candidate_id" => Keyword.get(route_opts, :route_candidate_id),
      "route_candidate_role" => Keyword.get(route_opts, :route_candidate_role),
      "route_candidate_index" => Keyword.get(route_opts, :route_candidate_index),
      "ordered_route_index" => Keyword.get(route_opts, :ordered_route_index),
      "ordered_route_count" => Keyword.get(route_opts, :ordered_route_count),
      "route_retry_index" => route_retry_index(route_opts),
      "route_retry_budget" => ResponseRetryBudget.initial(route_opts),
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
    Enum.map(candidates, fn {route, route_opts} ->
      route_opts =
        route_opts
        |> Keyword.put(:retry_policy, "ordered_route_fallback")
        |> Keyword.put(:route_retry_index, 0)
        |> maybe_put_opt(:ordered_route_fallback_reason, error.metadata["contract_failure"])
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
    |> maybe_keep_opt(base_opts, :openrouter_fallback_provider_strategy)
    |> maybe_keep_opt(base_opts, :llm_response_retry_budget)
    |> maybe_keep_opt(base_opts, :llm_response_retry_budget_remaining)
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
      "route_retry_index" => route_retry_index(route_opts),
      "route_retry_budget" => ResponseRetryBudget.initial(route_opts),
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

  defp retry_index(route_opts), do: Keyword.get(route_opts, :phase_retry_index, 0) + 1

  defp route_retry_index(route_opts) do
    case Keyword.get(route_opts, :route_retry_index) do
      value when is_integer(value) and value >= 0 -> value
      _value -> 0
    end
  end

  defp trace_public_id(%RetrievalTrace{} = trace), do: trace.public_id
  defp trace_public_id(_trace), do: nil

  defp openrouter_models(route, llm_opts) do
    llm_opts[:models] ||
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:models, [route.model])
  end

  defp default_llm_model do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:default_model, "unknown")
  end
end
