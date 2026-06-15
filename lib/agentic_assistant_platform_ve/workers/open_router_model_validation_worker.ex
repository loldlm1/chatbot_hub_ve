defmodule AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker do
  @moduledoc """
  Durable OpenRouter model admission worker.

  The worker owns state transitions and delegates provider-facing validation to
  `OpenRouterModelValidator`. Validation failures are terminal for the Oban job
  because retry counting is stored on the catalog model itself.
  """

  use Oban.Worker, queue: :llm_validation, max_attempts: 1

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.Operations.OpenRouterModelValidator

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"open_router_model_id" => model_id}}) do
    validate_model(model_id)
  end

  def perform(%Oban.Job{}), do: {:cancel, "OpenRouter model id missing"}

  def enqueue(model_or_id, opts \\ []) do
    with {:ok, id} <- model_id(model_or_id) do
      %{"open_router_model_id" => id}
      |> new(
        unique: [
          period: Keyword.get(opts, :unique_period, 300),
          keys: [:open_router_model_id],
          states: [:available, :scheduled, :executing]
        ]
      )
      |> Oban.insert()
    end
  end

  def validate_model(model_or_id, opts \\ []) do
    with {:ok, %{model: %OpenRouterModel{} = model, validation_run: validation_run}} <-
           OpenRouterCatalog.start_validation(model_or_id),
         :ok <- ensure_claimed(validation_run) do
      model
      |> run_validator(opts)
      |> complete_validation(model)
    else
      {:error, :not_found} -> {:cancel, "OpenRouter model not found"}
      {:error, :not_retryable} -> {:cancel, "OpenRouter model validation is not retryable"}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp run_validator(%OpenRouterModel{} = model, opts) do
    validator = Keyword.get(opts, :validator, OpenRouterModelValidator)
    validator.validate(model, opts)
  rescue
    error ->
      {:error,
       OpenRouterModelValidator.failure(
         "validator_exception",
         Exception.message(error),
         "worker",
         %{},
         %{"exception" => error.__struct__ |> Module.split() |> List.last()}
       )}
  end

  defp complete_validation({:ok, result}, %OpenRouterModel{} = model) do
    attrs = %{
      model_attrs: Map.get(result, :model_attrs, %{}),
      validation_run_attrs: Map.get(result, :validation_run_attrs, %{})
    }

    case OpenRouterCatalog.mark_validated(model, attrs) do
      {:ok, _result} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp complete_validation({:error, failure}, %OpenRouterModel{} = model) when is_map(failure) do
    attrs = %{
      step_summaries: Map.get(failure, :step_summaries, %{}),
      safe_failure_code: Map.get(failure, :code, "validation_failed"),
      safe_failure_message: Map.get(failure, :message, "OpenRouter model validation failed."),
      metadata: Map.get(failure, :metadata, %{}),
      chat_session_id: Map.get(failure, :chat_session_id)
    }

    case OpenRouterCatalog.mark_validation_failed(model, attrs) do
      {:ok, _result} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp complete_validation({:error, reason}, %OpenRouterModel{} = model) do
    failure =
      OpenRouterModelValidator.failure(
        "validation_failed",
        inspect(reason),
        "worker",
        %{},
        %{}
      )

    complete_validation({:error, failure}, model)
  end

  defp complete_validation(_result, %OpenRouterModel{} = model) do
    failure =
      OpenRouterModelValidator.failure(
        "invalid_validator_result",
        "OpenRouter model validator returned an invalid result.",
        "worker",
        %{},
        %{}
      )

    complete_validation({:error, failure}, model)
  end

  defp ensure_claimed(nil), do: {:error, :not_retryable}
  defp ensure_claimed(%{}), do: :ok

  defp model_id(%OpenRouterModel{id: id}) when is_integer(id), do: {:ok, id}
  defp model_id(id) when is_integer(id), do: {:ok, id}
  defp model_id(_model_or_id), do: {:error, :not_found}
end
