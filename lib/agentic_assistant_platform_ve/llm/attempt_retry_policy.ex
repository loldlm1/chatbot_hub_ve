defmodule AgenticAssistantPlatformVe.LLM.AttemptRetryPolicy do
  @moduledoc """
  Pure retry/fallback decisions for planned LLM attempts.

  This module does not execute providers and does not persist attempts. It only
  decides the next `llm_opts` for same-route contract retry, ordered-route
  fallback, or terminal stop.
  """

  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.ContractFailure
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  @default_response_retry_budget 1
  @max_response_retry_budget 2
  @same_route_retry_policy "structured_contract_retry"
  @ordered_route_fallback_policy "ordered_route_fallback"

  defmodule Decision do
    @moduledoc """
    Pure retry decision returned after a failed planned attempt.
    """

    @actions ~w(retry_same_route ordered_route_fallback stop)a

    @enforce_keys [:action, :reason, :llm_opts, :metadata]
    defstruct [
      :action,
      :reason,
      :failure,
      :retry_policy,
      llm_opts: [],
      route_ids: [],
      consume_response_retry_budget?: false,
      terminal?: false,
      metadata: %{}
    ]

    @type action :: :retry_same_route | :ordered_route_fallback | :stop

    @type t :: %__MODULE__{
            action: action(),
            reason: String.t(),
            failure: String.t() | nil,
            retry_policy: String.t() | nil,
            llm_opts: keyword(),
            route_ids: [String.t()],
            consume_response_retry_budget?: boolean(),
            terminal?: boolean(),
            metadata: map()
          }

    def actions, do: @actions
  end

  def same_route_retry_policy, do: @same_route_retry_policy
  def ordered_route_fallback_policy, do: @ordered_route_fallback_policy
  def default_response_retry_budget, do: @default_response_retry_budget
  def max_response_retry_budget, do: @max_response_retry_budget

  def decide(result, llm_opts \\ [], prior_results \\ [])

  def decide(%Result{status: :succeeded} = result, llm_opts, _prior_results) do
    stop(result, llm_opts, "succeeded")
  end

  def decide(%Result{} = result, llm_opts, prior_results) when is_list(llm_opts) do
    classification = result.classification || ContractFailure.classify(result.error)

    cond do
      terminal_failure?(result, classification) ->
        stop(result, llm_opts, classification.failure || "terminal_failure")

      same_route_retry_allowed?(result, classification, llm_opts, prior_results) ->
        retry_same_route(result, classification, llm_opts)

      ordered_route_fallback_allowed?(result, classification) ->
        ordered_route_fallback(result, classification, llm_opts)

      true ->
        stop(result, llm_opts, classification.failure || "retry_exhausted")
    end
  end

  def response_retry_initial(opts) when is_list(opts) do
    opts
    |> Keyword.get(:llm_response_retry_budget, @default_response_retry_budget)
    |> normalize_response_retry_budget()
  end

  def response_retry_remaining(opts) when is_list(opts) do
    case Keyword.fetch(opts, :llm_response_retry_budget_remaining) do
      {:ok, value} -> normalize_response_retry_budget(value)
      :error -> response_retry_initial(opts)
    end
  end

  def response_retry_remaining(_opts), do: @default_response_retry_budget

  def consume_response_retry_budget(opts) when is_list(opts) do
    Keyword.put(
      opts,
      :llm_response_retry_budget_remaining,
      max(response_retry_remaining(opts) - 1, 0)
    )
  end

  def normalize_response_retry_budget(value) when is_integer(value),
    do: value |> max(0) |> min(@max_response_retry_budget)

  def normalize_response_retry_budget(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} -> normalize_response_retry_budget(integer)
      _other -> @default_response_retry_budget
    end
  end

  def normalize_response_retry_budget(_value), do: @default_response_retry_budget

  def max_attempts(opts) when is_list(opts) do
    route_count =
      opts
      |> Keyword.get(:route_ids, [])
      |> RouteCatalog.normalize_route_ids()
      |> length()
      |> max(1)

    Keyword.get(opts, :max_attempts, route_count * (response_retry_initial(opts) + 1))
    |> normalize_max_attempts()
  end

  def max_attempts(_opts), do: normalize_max_attempts(@default_response_retry_budget + 1)

  def normalize_max_attempts(value) when is_integer(value) and value > 0,
    do: min(value, 12)

  def normalize_max_attempts(_value), do: 2

  def remaining_route_ids(%AttemptPlan{} = plan) do
    route_ids = RouteCatalog.normalize_route_ids(plan.candidate_route_ids)

    cond do
      route_ids == [] ->
        []

      is_binary(plan.route_id) and plan.route_id != "" ->
        remaining_after_route_id(route_ids, plan.route_id)

      true ->
        Enum.drop(route_ids, 1)
    end
  end

  defp terminal_failure?(%Result{status: status}, _classification)
       when status in [:budget_or_capacity_error, :terminal_no_route],
       do: true

  defp terminal_failure?(_result, %ContractFailure{message_refusal: true}), do: true
  defp terminal_failure?(_result, %ContractFailure{terminal: true, retryable: false}), do: true
  defp terminal_failure?(_result, _classification), do: false

  defp same_route_retry_allowed?(%Result{} = result, classification, llm_opts, _prior_results) do
    structured_contract_failure?(result) and
      classification.retryable and
      classification.same_route_retry and
      not classification.message_refusal and
      response_retry_remaining(llm_opts) > 0
  end

  defp ordered_route_fallback_allowed?(%Result{plan: %AttemptPlan{} = plan}, classification) do
    classification.route_fallback and
      not classification.message_refusal and
      remaining_route_ids(plan) != []
  end

  defp structured_contract_failure?(%Result{status: :contract_error}), do: true

  defp structured_contract_failure?(%Result{error: %Error{} = error}),
    do: ContractFailure.structured_contract_failure?(error)

  defp structured_contract_failure?(_result), do: false

  defp retry_same_route(%Result{plan: %AttemptPlan{} = plan}, classification, llm_opts) do
    llm_opts =
      llm_opts
      |> consume_response_retry_budget()
      |> Keyword.put(:retry_policy, @same_route_retry_policy)
      |> Keyword.put(:structured_contract_retry, true)
      |> Keyword.put(:phase_retry_index, plan.phase_retry_index + 1)
      |> Keyword.put(:route_retry_index, plan.route_retry_index + 1)
      |> maybe_put(:route_id, plan.route_id)
      |> maybe_put(:route_ids, plan.candidate_route_ids)
      |> maybe_put(:model, plan.model)
      |> maybe_put(:models, [plan.model])

    %Decision{
      action: :retry_same_route,
      reason: classification.failure,
      failure: classification.failure,
      retry_policy: @same_route_retry_policy,
      llm_opts: llm_opts,
      route_ids: plan.candidate_route_ids,
      consume_response_retry_budget?: true,
      metadata:
        %{
          "retry_policy" => @same_route_retry_policy,
          "failure" => classification.failure,
          "failure_subcategory" => classification.failure_subcategory,
          "retry_economics" => classification.retry_economics,
          "phase_retry_index" => plan.phase_retry_index + 1,
          "route_retry_index" => plan.route_retry_index + 1,
          "llm_response_retry_remaining" => response_retry_remaining(llm_opts)
        }
        |> compact_metadata()
    }
  end

  defp ordered_route_fallback(%Result{plan: %AttemptPlan{} = plan}, classification, llm_opts) do
    remaining_route_ids = remaining_route_ids(plan)
    next_route_id = List.first(remaining_route_ids)

    llm_opts =
      llm_opts
      |> Keyword.delete(:model)
      |> Keyword.delete(:models)
      |> Keyword.delete(:route_candidate_id)
      |> Keyword.delete(:route_candidate_index)
      |> Keyword.delete(:route_candidate_role)
      |> Keyword.delete(:route_candidate_models)
      |> Keyword.delete(:structured_contract_retry)
      |> Keyword.delete(:llm_response_retry_budget_remaining)
      |> Keyword.put(:route_ids, remaining_route_ids)
      |> Keyword.put(:candidate_route_ids, plan.candidate_route_ids)
      |> Keyword.put(:retry_policy, @ordered_route_fallback_policy)
      |> Keyword.put(:phase_retry_index, plan.phase_retry_index + 1)
      |> Keyword.put(:route_retry_index, 0)
      |> Keyword.put(:ordered_route_fallback_reason, classification.failure)
      |> maybe_put(:route_id, next_route_id)
      |> maybe_put(:fallback_from_route_id, plan.route_id)

    %Decision{
      action: :ordered_route_fallback,
      reason: classification.failure,
      failure: classification.failure,
      retry_policy: @ordered_route_fallback_policy,
      llm_opts: llm_opts,
      route_ids: remaining_route_ids,
      metadata:
        %{
          "retry_policy" => @ordered_route_fallback_policy,
          "failure" => classification.failure,
          "failure_subcategory" => classification.failure_subcategory,
          "retry_economics" => classification.retry_economics,
          "fallback_from_route_id" => plan.route_id,
          "route_ids" => remaining_route_ids,
          "phase_retry_index" => plan.phase_retry_index + 1,
          "route_retry_index" => 0
        }
        |> compact_metadata()
    }
  end

  defp stop(%Result{} = result, llm_opts, reason) do
    %Decision{
      action: :stop,
      reason: reason,
      failure: result.classification && result.classification.failure,
      llm_opts: llm_opts,
      terminal?: true,
      metadata:
        %{
          "retry_policy" => "stop",
          "reason" => reason,
          "failure_subcategory" =>
            result.classification && result.classification.failure_subcategory,
          "retry_economics" => result.classification && result.classification.retry_economics
        }
        |> compact_metadata()
    }
  end

  defp remaining_after_route_id(route_ids, current_route_id) do
    case Enum.split_while(route_ids, &(&1 != current_route_id)) do
      {_seen, [_current | remaining]} -> remaining
      _not_found -> Enum.drop(route_ids, 1)
    end
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, []), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp compact_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end
end
