defmodule AgenticAssistantPlatformVe.Workers.OpenRouterGenerationReconciliationWorker do
  @moduledoc """
  Reconciles OpenRouter generation accounting for attempts with provider ids.

  This is a repair/audit path. Normal chat attempts use response `usage`
  directly; the worker fills gaps when generation metadata is available later.
  """

  use Oban.Worker, queue: :usage, max_attempts: 5

  import Ecto.Query

  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.GenerationClient
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "attempt_id" => attempt_id}}) do
    with {:ok, tenant_id} <- integer_id(tenant_id),
         {:ok, attempt_id} <- integer_id(attempt_id),
         %Tenant{} = tenant <- Repo.get(Tenant, tenant_id),
         %Attempt{} = attempt <- attempt_for(tenant_id, attempt_id) do
      tenant
      |> Tenants.scope_for_tenant()
      |> reconcile_attempt(attempt)
      |> worker_result()
    else
      nil -> {:cancel, "OpenRouter generation reconciliation target not found"}
      {:error, :invalid_id} -> {:cancel, "OpenRouter generation reconciliation id invalid"}
    end
  end

  def perform(%Oban.Job{}), do: {:cancel, "OpenRouter generation reconciliation args missing"}

  def enqueue(attempt_or_tenant_id, opts_or_attempt_id \\ [], opts \\ [])

  def enqueue(%Attempt{} = attempt, opts, []) when is_list(opts) do
    enqueue(attempt.tenant_id, attempt.id, opts)
  end

  def enqueue(tenant_id, attempt_id, opts)
      when is_integer(tenant_id) and is_integer(attempt_id) do
    %{"tenant_id" => tenant_id, "attempt_id" => attempt_id}
    |> new(
      unique: [
        period: Keyword.get(opts, :unique_period, 3_600),
        keys: [:tenant_id, :attempt_id],
        states: [:available, :scheduled, :executing]
      ]
    )
    |> Oban.insert()
  end

  def enqueue(_tenant_id, _attempt_id, _opts), do: {:error, :invalid_attempt}

  def reconcile_attempt(%Scope{} = scope, %Attempt{} = attempt, opts \\ []) do
    with :ok <- ensure_attempt_tenant(scope, attempt),
         :ok <- ensure_openrouter_attempt(attempt),
         {:ok, generation_id} <- generation_id(attempt),
         :ok <- ensure_not_reconciled(attempt, generation_id),
         {:ok, usage} <- GenerationClient.fetch(generation_id, attempt.model, opts) do
      metadata =
        usage.metadata
        |> Map.put_new("generation_id", generation_id)
        |> Map.put("usage_source", "openrouter_generation")

      Attempts.reconcile_provider_usage(scope, attempt, %{
        input_tokens: usage.input_tokens,
        output_tokens: usage.output_tokens,
        estimated_cost_micros: usage.estimated_cost_micros,
        provider_actual_cost_micros: usage.provider_actual_cost_micros,
        metadata: metadata
      })
    else
      :skip -> {:ok, :skipped}
      {:error, %Error{} = error} -> handle_client_error(scope, attempt, error)
      {:error, reason} -> {:error, reason}
    end
  end

  defp attempt_for(tenant_id, attempt_id) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^tenant_id)
    |> where([attempt], attempt.id == ^attempt_id)
    |> Repo.one()
  end

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if scope.tenant_id == attempt.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_openrouter_attempt(%Attempt{provider: "openrouter"}), do: :ok
  defp ensure_openrouter_attempt(%Attempt{}), do: :skip

  defp generation_id(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}
    correlation = metadata["provider_correlation"] || %{}

    [
      metadata["generation_id"],
      correlation["generation_id"],
      correlation["body_id"],
      metadata["id"]
    ]
    |> Enum.find(&present?/1)
    |> case do
      id when is_binary(id) -> {:ok, id}
      _other -> :skip
    end
  end

  defp ensure_not_reconciled(%Attempt{} = attempt, generation_id) do
    metadata = attempt.metadata || %{}

    if metadata["generation_reconciliation_status"] == "succeeded" and
         metadata["generation_id"] in [nil, generation_id] do
      :skip
    else
      :ok
    end
  end

  defp handle_client_error(%Scope{} = scope, %Attempt{} = attempt, %Error{} = error) do
    if retryable?(error) do
      {:error, Error.sanitize_message(error.message)}
    else
      _ignored =
        Attempts.merge_metadata(scope, attempt, %{
          "generation_reconciliation_status" => reconciliation_status(error),
          "generation_reconciliation_error_type" => Atom.to_string(error.type),
          "generation_reconciliation_error_status" => error.metadata["status"]
        })

      {:cancel, Error.sanitize_message(error.message)}
    end
  end

  defp worker_result({:ok, _result}), do: :ok
  defp worker_result({:error, reason}), do: {:error, inspect(reason)}
  defp worker_result({:cancel, reason}), do: {:cancel, reason}

  defp retryable?(%Error{metadata: metadata}), do: metadata["retryable"] == true

  defp reconciliation_status(%Error{metadata: %{"status" => 404}}), do: "not_found"
  defp reconciliation_status(%Error{}), do: "failed"

  defp integer_id(id) when is_integer(id), do: {:ok, id}

  defp integer_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {integer, ""} -> {:ok, integer}
      _other -> {:error, :invalid_id}
    end
  end

  defp integer_id(_id), do: {:error, :invalid_id}

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false
end
