defmodule AgenticAssistantPlatformVe.LLM.AttemptRuntime do
  @moduledoc """
  Shared single-attempt LLM runtime skeleton.

  Sprint 2 intentionally does not replace existing chat or AgentMemory callers.
  It provides a behavior-neutral execution path that plans one attempt, calls the
  existing LLM router/provider boundary, and optionally validates the response
  through a caller-owned contract function.
  """

  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.AttemptPlanMetadata
  alias AgenticAssistantPlatformVe.LLM.AttemptRetryPolicy
  alias AgenticAssistantPlatformVe.LLM.ContractFailure
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  defmodule Result do
    @moduledoc """
    Normalized result for one planned LLM attempt.
    """

    alias AgenticAssistantPlatformVe.LLM.AttemptPlan
    alias AgenticAssistantPlatformVe.LLM.ContractFailure
    alias AgenticAssistantPlatformVe.LLM.Error
    alias AgenticAssistantPlatformVe.LLM.Response

    @statuses ~w(
      succeeded
      provider_error
      contract_error
      budget_or_capacity_error
      terminal_no_route
    )a

    @enforce_keys [:status, :plan, :metadata]
    defstruct [
      :status,
      :plan,
      :response,
      :error,
      :normalized,
      :classification,
      :context,
      metadata: %{}
    ]

    @type status ::
            :succeeded
            | :provider_error
            | :contract_error
            | :budget_or_capacity_error
            | :terminal_no_route

    @type t :: %__MODULE__{
            status: status(),
            plan: AttemptPlan.t(),
            response: Response.t() | nil,
            error: Error.t() | nil,
            normalized: term(),
            classification: ContractFailure.t() | nil,
            context: term(),
            metadata: map()
          }

    def statuses, do: @statuses
  end

  defmodule Run do
    @moduledoc """
    Final result for a bounded attempt-runtime execution.
    """

    alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
    alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.PinnedRoute

    @statuses ~w(succeeded failed)a

    @enforce_keys [:status, :result, :attempts, :metadata]
    defstruct [
      :status,
      :result,
      :pinned_route,
      attempts: [],
      decisions: [],
      metadata: %{}
    ]

    @type status :: :succeeded | :failed

    @type t :: %__MODULE__{
            status: status(),
            result: Result.t(),
            attempts: [Result.t()],
            decisions: [map()],
            pinned_route: PinnedRoute.t() | nil,
            metadata: map()
          }

    def statuses, do: @statuses
  end

  defmodule PinnedRoute do
    @moduledoc """
    Safe route/model pin captured from a successful attempt.
    """

    @enforce_keys [:provider, :model]
    defstruct [
      :provider,
      :model,
      :route_id,
      :route_candidate_id,
      :retry_policy,
      metadata: %{}
    ]

    @type t :: %__MODULE__{
            provider: String.t(),
            model: String.t(),
            route_id: String.t() | nil,
            route_candidate_id: String.t() | nil,
            retry_policy: String.t() | nil,
            metadata: map()
          }
  end

  @type validator ::
          (Response.t() -> {:ok, term()} | {:error, Error.t()} | {:error, term()})
          | :skip
          | nil

  @doc """
  Executes exactly one planned LLM attempt.

  The returned tagged tuple mirrors success/failure without raising:

  - `{:ok, %Result{status: :succeeded}}`
  - `{:error, %Result{status: failure_status}}`
  """
  def complete_once(%Request{} = request, llm_opts \\ [], opts \\ []) when is_list(llm_opts) do
    validator = Keyword.get(opts, :validator)

    case prepare_once(request, llm_opts, opts) do
      {:ok, route, route_opts, plan} ->
        case prepare_attempt_context(route, route_opts, plan, opts) do
          {:ok, route_opts, context} ->
            route
            |> complete_prepared(route_opts, opts)
            |> handle_provider_result(plan, validator, context)

          {:error, %Result{} = result} ->
            {:error, result}
        end

      {:error, %Result{} = result} ->
        {:error, result}
    end
  end

  @doc """
  Executes a bounded retry/fallback loop around `complete_once/3`.
  """
  def complete_with_retries(%Request{} = request, llm_opts \\ [], opts \\ [])
      when is_list(llm_opts) do
    max_attempts =
      case Keyword.fetch(opts, :max_attempts) do
        {:ok, value} -> AttemptRetryPolicy.normalize_max_attempts(value)
        :error -> AttemptRetryPolicy.max_attempts(llm_opts)
      end

    do_complete_with_retries(request, llm_opts, opts, [], [], max_attempts)
  end

  def complete(%Request{} = request, llm_opts \\ [], opts \\ []),
    do: complete_with_retries(request, llm_opts, opts)

  def succeeded?(%Result{status: :succeeded}), do: true
  def succeeded?(_result), do: false

  def failed?(%Result{status: :succeeded}), do: false
  def failed?(%Result{}), do: true
  def failed?(_result), do: false

  def pin_winning_route(%Run{status: :succeeded, result: %Result{} = result}),
    do: pin_winning_route(result)

  def pin_winning_route(%Result{status: :succeeded, plan: %AttemptPlan{} = plan}) do
    pinned = %PinnedRoute{
      provider: plan.selected_provider || plan.provider,
      model: plan.selected_model || plan.model,
      route_id: plan.route_id,
      route_candidate_id: plan.route_candidate_id,
      retry_policy: plan.retry_policy,
      metadata:
        AttemptPlanMetadata.from_plan(plan, %{
          "status" => "pinned_route",
          "route_id" => plan.route_id,
          "route_candidate_id" => plan.route_candidate_id,
          "retry_policy" => plan.retry_policy
        })
    }

    {:ok, pinned}
  end

  def pin_winning_route(_result), do: {:error, :no_successful_route}

  def pinned_route_opts(%PinnedRoute{} = pinned, opts \\ []) do
    opts
    |> Keyword.put(:provider, pinned.provider)
    |> Keyword.put(:model, pinned.model)
    |> Keyword.put(:models, [pinned.model])
    |> maybe_put_opt(:route_id, pinned.route_id)
    |> maybe_put_opt(:route_ids, if(pinned.route_id, do: [pinned.route_id], else: []))
    |> maybe_put_opt(:route_candidate_id, pinned.route_candidate_id)
    |> Keyword.put(:pinned_route, true)
  end

  defp do_complete_with_retries(_request, _llm_opts, _opts, attempts, decisions, max_attempts)
       when length(attempts) >= max_attempts do
    result = List.last(attempts)

    {:error,
     %Run{
       status: :failed,
       result: result,
       attempts: attempts,
       decisions: decisions,
       metadata: %{
         "status" => "failed",
         "terminal_reason" => "max_attempts_reached",
         "attempt_count" => length(attempts)
       }
     }}
  end

  defp do_complete_with_retries(request, llm_opts, opts, attempts, decisions, max_attempts) do
    case before_retry(opts) do
      :ok ->
        complete_with_retries_after_checkpoint(
          request,
          llm_opts,
          opts,
          attempts,
          decisions,
          max_attempts
        )

      {:halt, reason} ->
        {:halt, reason}
    end
  end

  defp complete_with_retries_after_checkpoint(
         request,
         llm_opts,
         opts,
         attempts,
         decisions,
         max_attempts
       ) do
    case complete_once(request, llm_opts, opts) do
      {:ok, %Result{} = result} ->
        attempts = attempts ++ [result]
        {:ok, pinned_route} = pin_winning_route(result)

        {:ok,
         %Run{
           status: :succeeded,
           result: result,
           attempts: attempts,
           decisions: decisions,
           pinned_route: pinned_route,
           metadata: %{
             "status" => "succeeded",
             "attempt_count" => length(attempts),
             "winning_route_id" => pinned_route.route_id,
             "winning_provider" => pinned_route.provider,
             "winning_model" => pinned_route.model
           }
         }}

      {:error, %Result{} = result} ->
        attempts = attempts ++ [result]
        decision = AttemptRetryPolicy.decide(result, llm_opts, attempts)
        decisions = decisions ++ [decision.metadata]

        case decision.action do
          :stop ->
            {:error,
             %Run{
               status: :failed,
               result: result,
               attempts: attempts,
               decisions: decisions,
               metadata: %{
                 "status" => "failed",
                 "attempt_count" => length(attempts),
                 "terminal_reason" => decision.reason
               }
             }}

          _retry_or_fallback ->
            do_complete_with_retries(
              request,
              decision.llm_opts,
              opts,
              attempts,
              decisions,
              max_attempts
            )
        end
    end
  end

  defp before_retry(opts) do
    case Keyword.get(opts, :before_retry) do
      fun when is_function(fun, 0) ->
        normalize_before_retry_result(fun.())

      _other ->
        :ok
    end
  end

  defp normalize_before_retry_result(:ok), do: :ok
  defp normalize_before_retry_result({:halt, reason}), do: {:halt, reason}
  defp normalize_before_retry_result({:cancelled, _turn} = cancelled), do: {:halt, cancelled}
  defp normalize_before_retry_result(_other), do: :ok

  defp prepare_once(%Request{} = request, llm_opts, opts) do
    with {:ok, request, route_opts} <- apply_route_catalog(request, llm_opts),
         {:ok, route} <- LLM.prepare(request, route_opts),
         {:ok, plan} <- AttemptPlan.from_route(route, route_opts, opts) do
      {:ok, route, route_opts, plan}
    else
      {:error, %Error{} = error} ->
        plan = fallback_plan(request, llm_opts, opts, error)
        {:error, failure_result(failure_status(error), plan, error)}

      {:error, reason} ->
        error = Error.configuration_error("LLM attempt could not be planned", safe_reason(reason))
        plan = fallback_plan(request, llm_opts, opts, error)
        {:error, failure_result(:terminal_no_route, plan, error)}
    end
  end

  defp apply_route_catalog(%Request{} = request, llm_opts) do
    route_id = Keyword.get(llm_opts, :route_id)
    route_ids = RouteCatalog.normalize_route_ids(Keyword.get(llm_opts, :route_ids))

    candidate_route_ids =
      RouteCatalog.normalize_route_ids(Keyword.get(llm_opts, :candidate_route_ids))

    cond do
      is_binary(route_id) and route_id != "" and candidate_route_ids != [] ->
        apply_route_candidate_attrs(request, llm_opts, route_id, candidate_route_ids)

      route_ids != [] ->
        route_id =
          if is_binary(route_id) and route_id != "", do: route_id, else: List.first(route_ids)

        apply_route_candidate_attrs(request, llm_opts, route_id, route_ids)

      is_binary(route_id) and route_id != "" ->
        apply_route_attrs(request, llm_opts, route_id)

      true ->
        {:ok, request, llm_opts}
    end
  end

  defp apply_route_candidate_attrs(%Request{} = request, llm_opts, route_id, route_ids) do
    with {:ok, candidate_attrs} <-
           RouteCatalog.route_candidate_attrs(route_ids,
             daily_attempt_limit: Keyword.get(llm_opts, :live_qa_daily_attempt_limit),
             openrouter_provider_strategy: Keyword.get(llm_opts, :openrouter_provider_strategy)
           ),
         %{} = attrs <- Enum.find(candidate_attrs, &(&1.route_id == route_id)) do
      route_opts =
        llm_opts
        |> Keyword.merge(attrs.llm_opts)
        |> Keyword.put(:route_id, attrs.route_id)
        |> Keyword.put(:route_ids, Keyword.get(llm_opts, :route_ids, route_ids))
        |> Keyword.put(:candidate_route_ids, route_ids)
        |> Keyword.put(:ordered_route_index, attrs.candidate_index)
        |> Keyword.put(:ordered_route_count, length(candidate_attrs))
        |> Keyword.put_new(:route_retry_index, 0)

      request =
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

      {:ok, request, route_opts}
    else
      nil ->
        {:error,
         Error.configuration_error("LLM route is not in the candidate list", %{
           route_id: route_id
         })}

      {:error, %Error{} = error} ->
        {:error, error}
    end
  end

  defp apply_route_attrs(%Request{} = request, llm_opts, route_id) do
    with {:ok, attrs} <- RouteCatalog.route_attrs(route_id, llm_opts) do
      route_opts =
        llm_opts
        |> Keyword.merge(attrs.llm_opts)
        |> Keyword.put(:route_id, attrs.route_id)

      request =
        %{
          request
          | model: attrs.model,
            metadata: Map.put(request.metadata || %{}, "route_id", attrs.route_id)
        }

      {:ok, request, route_opts}
    end
  end

  defp complete_prepared(route, route_opts, opts) do
    case Keyword.get(opts, :complete_prepared) do
      complete_prepared when is_function(complete_prepared, 2) ->
        complete_prepared.(route, route_opts)

      _other ->
        LLM.complete_prepared(route, route_opts)
    end
  end

  defp prepare_attempt_context(route, route_opts, %AttemptPlan{} = plan, opts) do
    case Keyword.get(opts, :before_attempt) do
      before_attempt when is_function(before_attempt, 3) ->
        case before_attempt.(route, route_opts, plan) do
          {:ok, updated_route_opts, context} when is_list(updated_route_opts) ->
            {:ok, updated_route_opts, context}

          {:ok, updated_route_opts} when is_list(updated_route_opts) ->
            {:ok, updated_route_opts, nil}

          {:error, %Error{} = error} ->
            {:error, failure_result(:provider_error, plan, error)}

          {:error, reason} ->
            error =
              Error.configuration_error(
                "LLM attempt could not be initialized",
                safe_reason(reason)
              )

            {:error, failure_result(:terminal_no_route, plan, error)}
        end

      _other ->
        {:ok, route_opts, nil}
    end
  end

  defp handle_provider_result(
         {:ok, %Response{} = response},
         %AttemptPlan{} = plan,
         validator,
         context
       ) do
    case validate_response(response, validator) do
      {:ok, normalized} ->
        {:ok, success_result(plan, response, normalized, context)}

      {:error, %Error{} = error} ->
        {:error, failure_result(:contract_error, plan, error, response, context)}
    end
  end

  defp handle_provider_result(
         {:error, %Error{} = error},
         %AttemptPlan{} = plan,
         _validator,
         context
       ) do
    {:error, failure_result(failure_status(error), plan, error, nil, context)}
  end

  defp handle_provider_result({:error, reason}, %AttemptPlan{} = plan, _validator, context) do
    error = Error.invalid_response("LLM provider returned an invalid result", safe_reason(reason))
    {:error, failure_result(:provider_error, plan, error, nil, context)}
  end

  defp handle_provider_result(_other, %AttemptPlan{} = plan, _validator, context) do
    error = Error.invalid_response("LLM provider returned an invalid result")
    {:error, failure_result(:provider_error, plan, error, nil, context)}
  end

  defp validate_response(%Response{} = response, validator) when is_function(validator, 1) do
    case validator.(response) do
      {:ok, normalized} ->
        {:ok, normalized}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, contract_error(reason)}

      other ->
        {:error, contract_error(other)}
    end
  end

  defp validate_response(%Response{} = response, _validator), do: {:ok, response}

  defp contract_error(reason) do
    classification = ContractFailure.classify(reason)

    Error.invalid_response("LLM attempt response failed contract", %{
      "contract_failure" => classification.failure,
      "failure_category" => classification.category
    })
  end

  defp success_result(%AttemptPlan{} = plan, %Response{} = response, normalized, context) do
    %Result{
      status: :succeeded,
      plan: plan,
      response: response,
      normalized: normalized,
      context: context,
      metadata:
        plan
        |> AttemptPlanMetadata.from_plan(%{
          "status" => "succeeded",
          "provider" => response.provider,
          "model" => response.model
        })
    }
  end

  defp failure_result(
         status,
         %AttemptPlan{} = plan,
         %Error{} = error,
         response \\ nil,
         context \\ nil
       ) do
    classification = ContractFailure.classify(error)

    %Result{
      status: status,
      plan: plan,
      response: response,
      error: error,
      classification: classification,
      context: context,
      metadata:
        plan
        |> AttemptPlanMetadata.from_plan(%{
          "status" => Atom.to_string(status),
          "error_type" => Atom.to_string(error.type),
          "failure" => classification.failure,
          "failure_category" => classification.category,
          "retryable" => classification.retryable,
          "route_fallback" => classification.route_fallback
        })
    }
  end

  defp failure_status(%Error{type: type}) when type in [:budget_exceeded, :capacity_limited],
    do: :budget_or_capacity_error

  defp failure_status(%Error{type: :configuration_error}), do: :terminal_no_route
  defp failure_status(%Error{}), do: :provider_error

  defp fallback_plan(%Request{} = request, llm_opts, attrs, %Error{} = error) do
    provider =
      Keyword.get(llm_opts, :provider) ||
        error.metadata["provider"] ||
        error.metadata[:provider] ||
        "unknown"

    model =
      Keyword.get(llm_opts, :model) ||
        request.model ||
        error.metadata["model"] ||
        error.metadata[:model] ||
        "unknown"

    AttemptPlan.new!(%{
      provider: provider,
      model: model,
      requested_provider: provider,
      requested_model: model,
      selected_provider: provider,
      selected_model: model,
      route_id: Keyword.get(llm_opts, :route_id),
      route_ids: Keyword.get(llm_opts, :route_ids, []),
      attempt_type: Keyword.get(attrs, :attempt_type),
      workflow_phase: request.metadata["workflow_phase"],
      retry_policy: Keyword.get(llm_opts, :retry_policy),
      phase_retry_index: Keyword.get(llm_opts, :phase_retry_index, 0),
      route_retry_index: Keyword.get(llm_opts, :route_retry_index, 0),
      fallback_from_route_id: Keyword.get(llm_opts, :fallback_from_route_id),
      fallback: Keyword.get(llm_opts, :retry_policy) == "ordered_route_fallback",
      fallback_reason:
        Keyword.get(llm_opts, :ordered_route_fallback_reason) ||
          Keyword.get(llm_opts, :fallback_reason),
      response_format:
        Keyword.get(llm_opts, :response_format) || request.metadata["response_format"],
      structured_outputs:
        Keyword.get(llm_opts, :structured_outputs) || request.metadata["structured_outputs"],
      tools_enabled: Keyword.get(llm_opts, :tools_enabled, false),
      tool_choice: Keyword.get(llm_opts, :tool_choice),
      max_output_tokens: request.max_output_tokens,
      input_hash: request.metadata["input_hash"],
      input_message_count: request.metadata["input_message_count"]
    })
  end

  defp safe_reason(reason) do
    %{
      "failure_reason" =>
        reason
        |> inspect()
        |> String.replace(~r/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i, "[TOKEN]")
        |> String.replace(~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}/i, "[TOKEN]")
        |> String.slice(0, 240)
    }
  end

  defp maybe_put_opt(opts, _key, nil), do: opts
  defp maybe_put_opt(opts, _key, []), do: opts
  defp maybe_put_opt(opts, key, value), do: Keyword.put(opts, key, value)
end
