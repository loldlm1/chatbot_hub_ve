defmodule AgenticAssistantPlatformVe.Providers.OAuthRefresh do
  @moduledoc "One committed credential lease, bounded HTTP outside transactions, and fenced rotation."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Connection, Credentials, ReqLLMOAuthClient}
  alias AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant}

  @private [log: false, telemetry_event: nil]
  @lease_seconds 30

  def refresh(%Scope{} = scope, id, opts \\ []) do
    case claim(scope, id, opts) do
      {:ok, {:ready, row}} -> {:ok, Providers.safe(row)}
      {:ok, {:claimed, row}} -> dispatch(scope, row, opts)
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  rescue
    _ -> {:error, :refresh_uncertain}
  catch
    :exit, _ -> {:error, :refresh_uncertain}
  end

  defp claim(scope, id, opts) do
    Repo.transaction(
      fn ->
        row = locked!(scope, id)
        now = DateTime.utc_now()

        cond do
          not row.enabled ->
            {:error, :connection_disabled}

          opts[:expected_generation] && opts[:expected_generation] != row.generation ->
            {:error, :stale_generation}

          row.state == "refreshing" and DateTime.compare(row.lease_expires_at, now) != :gt ->
            transition!(row, %{
              state: "refresh_uncertain",
              last_error: "expired_refresh_lease",
              lease_id: nil,
              lease_expires_at: nil
            })

            {:error, :refresh_uncertain}

          row.state == "refreshing" ->
            {:error, :refresh_in_progress}

          row.state == "refresh_uncertain" ->
            {:error, :refresh_uncertain}

          row.state == "reconnect_required" ->
            {:error, :reconnect_required}

          row.auth_mode != "oauth" ->
            {:ready, row}

          not is_nil(row.account_fingerprint) and opts[:force] != true and
              DateTime.compare(row.access_expires_at, DateTime.add(now, 60)) == :gt ->
            {:ready, row}

          true ->
            {:claimed,
             transition!(row, %{
               state: "refreshing",
               lease_id: Ecto.UUID.generate(),
               lease_expires_at: DateTime.add(now, @lease_seconds),
               last_error: nil
             })}
        end
      end,
      @private
    )
  end

  defp dispatch(scope, row, opts) do
    case Credentials.decrypt(row, row.encrypted_credentials) do
      {:ok, credentials} ->
        timeout = min(max(opts[:timeout] || 10_000, 1), 10_000)
        deadline = System.monotonic_time(:millisecond) + timeout
        guard = fn -> wire_guard(scope, row) end
        client_opts = Keyword.merge(opts, deadline: deadline, guard: guard)
        task = Task.async(fn -> ReqLLMOAuthClient.refresh(credentials, client_opts) end)

        result =
          case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
            {:ok, result} -> result
            _ -> {:error, :refresh_uncertain}
          end

        finish(scope, row, credentials, result)

      _ ->
        finish(scope, row, %{}, {:error, :invalid_grant})
    end
  end

  defp finish(scope, leased, original, result) do
    case Repo.transaction(
           fn ->
             row = locked!(scope, leased.id)

             if row.generation != leased.generation or row.lease_id != leased.lease_id or
                  row.state != "refreshing" or not row.enabled,
                do: Repo.rollback(:stale_generation)

             if DateTime.compare(row.lease_expires_at, DateTime.utc_now()) != :gt do
               transition!(row, %{
                 state: "refresh_uncertain",
                 last_error: "expired_refresh_lease",
                 lease_id: nil,
                 lease_expires_at: nil
               })

               {:error, :refresh_uncertain}
             else
               commit_result(row, original, result)
             end
           end,
           @private
         ) do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  defp commit_result(row, original, {:ok, refreshed}) do
    with {:ok, normalized} <- normalize_rotated(refreshed, original),
         generation = row.generation + 1,
         {:ok, ciphertext} <- Credentials.encrypt(%{row | generation: generation}, normalized) do
      fingerprint =
        :crypto.hash(:sha256, "openai/oauth/" <> normalized["account_id"])
        |> Base.encode16(case: :lower)

      updated =
        transition!(row, %{
          state: "ready",
          generation: generation,
          encrypted_credentials: ciphertext,
          access_expires_at: Credentials.expiry("oauth", normalized),
          account_fingerprint: fingerprint,
          refreshed_at: DateTime.utc_now(),
          lease_id: nil,
          lease_expires_at: nil,
          last_error: nil
        })

      :ok = RefreshWorker.schedule(updated)

      {:ok, Providers.safe(updated)}
    else
      _ -> commit_result(row, original, {:error, :refresh_uncertain})
    end
  end

  defp commit_result(row, _original, {:error, :not_dispatched}) do
    transition!(row, %{
      state: "ready",
      lease_id: nil,
      lease_expires_at: nil,
      last_error: nil
    })

    {:error, :not_dispatched}
  end

  defp commit_result(row, _original, {:error, reason}) do
    reconnect? = reason == :invalid_grant
    state = if reconnect?, do: "reconnect_required", else: "refresh_uncertain"

    transition!(row, %{
      state: state,
      lease_id: nil,
      lease_expires_at: nil,
      last_error: if(reconnect?, do: "invalid_grant", else: "uncertain_refresh")
    })

    {:error, if(reconnect?, do: :reconnect_required, else: :refresh_uncertain)}
  end

  defp normalize_rotated(
         %{
           "access" => access,
           "refresh" => refresh,
           "expires" => expires,
           "accountId" => account
         },
         original
       ) do
    with true <- account == original["account_id"] and is_binary(account),
         true <- is_integer(expires),
         {:ok, expiry} <- DateTime.from_unix(expires, :millisecond),
         :gt <- DateTime.compare(expiry, DateTime.utc_now()) do
      Credentials.normalize("oauth", %{
        access_token: access,
        refresh_token: refresh,
        account_id: account,
        expires_at: expiry
      })
    else
      _ -> {:error, :invalid_credentials}
    end
  end

  defp normalize_rotated(_, _), do: {:error, :invalid_credentials}

  defp wire_guard(scope, leased) do
    with {:ok, _} <- Providers.get(scope, leased.id),
         {:ok, row} <- Providers.fetch_active(scope.tenant_id, leased.id),
         true <-
           row.enabled and row.state == "refreshing" and row.generation == leased.generation and
             row.lease_id == leased.lease_id and
             DateTime.compare(row.lease_expires_at, DateTime.utc_now()) == :gt do
      :ok
    else
      _ -> {:error, :stale_generation}
    end
  end

  defp locked!(scope, id) do
    if not Scope.active?(scope), do: Repo.rollback(:forbidden)

    tenant =
      Repo.one(
        from(t in Tenant,
          where:
            t.id == ^scope.tenant_id and
              t.public_id == ^scope.tenant_public_id and t.status == "active",
          lock: "FOR UPDATE"
        ),
        @private
      )

    if is_nil(tenant), do: Repo.rollback(:forbidden)

    with {:ok, id} <- Ecto.UUID.cast(id),
         row when not is_nil(row) <-
           Repo.one(
             from(c in Connection,
               where: c.tenant_id == ^scope.tenant_id and c.id == ^id,
               lock: "FOR UPDATE"
             ),
             @private
           ) do
      row
    else
      _ -> Repo.rollback(:not_found)
    end
  end

  defp transition!(row, changes) do
    case Repo.update(Connection.changeset(row, changes), @private) do
      {:ok, updated} -> updated
      {:error, _} -> Repo.rollback(:refresh_uncertain)
    end
  end
end
