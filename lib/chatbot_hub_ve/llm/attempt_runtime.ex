defmodule ChatbotHubVe.LLM.AttemptRuntime do
  @moduledoc """
  Shared single-attempt LLM runtime skeleton.

  Sprint 2 intentionally does not replace existing chat or AgentMemory callers.
  It provides a behavior-neutral execution path that plans one attempt, calls the
  existing LLM router/provider boundary, and optionally validates the response
  through a caller-owned contract function.
  """

  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.AttemptPlan
  alias ChatbotHubVe.LLM.AttemptPlanMetadata
  alias ChatbotHubVe.LLM.ContractFailure
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.RouteCatalog

  defmodule Result do
    @moduledoc """
    Normalized result for one planned LLM attempt.
    """

    alias ChatbotHubVe.LLM.AttemptPlan
    alias ChatbotHubVe.LLM.ContractFailure
    alias ChatbotHubVe.LLM.Error
    alias ChatbotHubVe.LLM.Response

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
            metadata: map()
          }

    def statuses, do: @statuses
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
        route
        |> LLM.complete_prepared(route_opts)
        |> handle_provider_result(plan, validator)

      {:error, %Result{} = result} ->
        {:error, result}
    end
  end

  def succeeded?(%Result{status: :succeeded}), do: true
  def succeeded?(_result), do: false

  def failed?(%Result{status: :succeeded}), do: false
  def failed?(%Result{}), do: true
  def failed?(_result), do: false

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
    case Keyword.get(llm_opts, :route_id) do
      route_id when is_binary(route_id) and route_id != "" ->
        apply_route_attrs(request, llm_opts, route_id)

      _other ->
        case RouteCatalog.normalize_route_ids(Keyword.get(llm_opts, :route_ids)) do
          [route_id | _rest] -> apply_route_attrs(request, llm_opts, route_id)
          [] -> {:ok, request, llm_opts}
        end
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

  defp handle_provider_result({:ok, %Response{} = response}, %AttemptPlan{} = plan, validator) do
    case validate_response(response, validator) do
      {:ok, normalized} ->
        {:ok, success_result(plan, response, normalized)}

      {:error, %Error{} = error} ->
        {:error, failure_result(:contract_error, plan, error, response)}
    end
  end

  defp handle_provider_result({:error, %Error{} = error}, %AttemptPlan{} = plan, _validator) do
    {:error, failure_result(failure_status(error), plan, error)}
  end

  defp handle_provider_result({:error, reason}, %AttemptPlan{} = plan, _validator) do
    error = Error.invalid_response("LLM provider returned an invalid result", safe_reason(reason))
    {:error, failure_result(:provider_error, plan, error)}
  end

  defp handle_provider_result(_other, %AttemptPlan{} = plan, _validator) do
    error = Error.invalid_response("LLM provider returned an invalid result")
    {:error, failure_result(:provider_error, plan, error)}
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

  defp success_result(%AttemptPlan{} = plan, %Response{} = response, normalized) do
    %Result{
      status: :succeeded,
      plan: plan,
      response: response,
      normalized: normalized,
      metadata:
        plan
        |> AttemptPlanMetadata.from_plan(%{
          "status" => "succeeded",
          "provider" => response.provider,
          "model" => response.model
        })
    }
  end

  defp failure_result(status, %AttemptPlan{} = plan, %Error{} = error, response \\ nil) do
    classification = ContractFailure.classify(error)

    %Result{
      status: status,
      plan: plan,
      response: response,
      error: error,
      classification: classification,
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
        |> String.replace(~r/chv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i, "[TOKEN]")
        |> String.replace(~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}/i, "[TOKEN]")
        |> String.slice(0, 240)
    }
  end
end
