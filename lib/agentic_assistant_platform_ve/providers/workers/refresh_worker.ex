defmodule AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker do
  @moduledoc "Refreshes one current credential generation; jobs never carry credentials."
  use Oban.Worker,
    queue: :provider_refresh,
    max_attempts: 3,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:tenant_id, :connection_id, :generation],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias AgenticAssistantPlatformVe.Providers.OAuthRefresh
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant}

  def schedule(
        %{auth_mode: "oauth", enabled: true, state: "ready", account_fingerprint: fingerprint} =
          row
      )
      when is_binary(fingerprint) do
    at = DateTime.add(row.access_expires_at, -60)
    at = if DateTime.compare(at, DateTime.utc_now()) == :lt, do: DateTime.utc_now(), else: at

    case %{tenant_id: row.tenant_id, connection_id: row.id, generation: row.generation}
         |> new(scheduled_at: at)
         |> Oban.insert() do
      {:ok, _} -> :ok
      _ -> Repo.rollback(:refresh_schedule_failed)
    end
  end

  def schedule(_), do: :ok

  @impl Oban.Worker
  def perform(job), do: perform(job, [])

  @doc false
  def perform(
        %Oban.Job{
          args: %{"tenant_id" => tenant_id, "connection_id" => id, "generation" => generation}
        },
        opts
      ) do
    case Repo.get(Tenant, tenant_id, log: false, telemetry_event: nil) do
      %Tenant{status: "active"} = tenant ->
        case OAuthRefresh.refresh(
               Scope.from_tenant(tenant),
               id,
               Keyword.put(opts, :expected_generation, generation)
             ) do
          {:ok, %{generation: ^generation, access_expires_at: expiry}} when not is_nil(expiry) ->
            {:snooze, max(1, DateTime.diff(expiry, DateTime.utc_now()) - 60)}

          {:ok, _} ->
            :ok

          {:error, :refresh_in_progress} ->
            {:snooze, 2}

          {:error, :not_dispatched} ->
            {:error, :not_dispatched}

          {:error, :refresh_uncertain} ->
            recover_lease(tenant_id, id, generation)

          {:error, reason} ->
            {:cancel, reason}
        end

      _ ->
        {:cancel, :forbidden}
    end
  end

  def perform(_, _), do: {:cancel, :invalid_job}

  defp recover_lease(tenant_id, id, generation) do
    case AgenticAssistantPlatformVe.Providers.fetch_active(tenant_id, id) do
      {:ok, %{generation: ^generation, state: "refreshing", lease_expires_at: expiry}} ->
        {:snooze, max(1, DateTime.diff(expiry, DateTime.utc_now()) + 1)}

      _ ->
        {:cancel, :refresh_uncertain}
    end
  end
end
