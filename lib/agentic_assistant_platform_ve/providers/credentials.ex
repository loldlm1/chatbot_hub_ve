defmodule AgenticAssistantPlatformVe.Providers.Credentials do
  @moduledoc "Authenticated identity-bound encrypted credentials and private transport resolution."
  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.OAuthRefresh
  alias AgenticAssistantPlatformVe.Tenants.{Scope, Tenant}
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Vault

  @identity_fields [:id, :tenant_id, :role, :provider, :auth_mode, :generation]

  defmodule Resolved do
    @moduledoc false
    @derive {Inspect, only: [:id, :tenant_id, :provider, :generation, :auth_mode]}
    defstruct [
      :id,
      :tenant_id,
      :provider,
      :generation,
      :auth_mode,
      :access_token,
      :api_key,
      :chatgpt_account_id
    ]

    def fetch(resolved, key), do: Map.fetch(resolved, key)
  end

  def encrypt(identity, credentials) do
    with {:ok, normalized} <- normalize(identity.auth_mode, credentials),
         {:ok, json} <-
           Jason.encode(%{
             version: 1,
             identity: identity_binding(identity),
             credentials: normalized
           }),
         {:ok, ciphertext} when is_binary(ciphertext) <- Vault.encrypt(json) do
      {:ok, ciphertext}
    else
      _ -> {:error, :invalid_credentials}
    end
  rescue
    _ -> {:error, :invalid_credentials}
  end

  def decrypt(identity, ciphertext) do
    with {:ok, plaintext} when is_binary(plaintext) <- Vault.decrypt(ciphertext),
         {:ok, %{"version" => 1, "identity" => stored, "credentials" => credentials}} <-
           Jason.decode(plaintext),
         true <- stored == identity_binding(identity),
         {:ok, normalized} <- normalize(identity.auth_mode, credentials) do
      {:ok, normalized}
    else
      _ -> {:error, :invalid_credentials}
    end
  rescue
    _ -> {:error, :invalid_credentials}
  end

  def resolve(model, refresh_opts \\ []) do
    with {:ok, connection} <- Providers.fetch_active(model.tenant_id, model.connection_id),
         :ok <- recover_expired_lease(connection),
         :ok <- ready(connection),
         true <- provider(connection) == model.provider,
         {:ok, connection} <- refresh_if_due(connection, refresh_opts),
         {:ok, credentials} <- decrypt(connection, connection.encrypted_credentials) do
      {:ok,
       %Resolved{
         id: connection.id,
         tenant_id: connection.tenant_id,
         generation: connection.generation,
         provider: model.provider,
         auth_mode: if(connection.auth_mode == "oauth", do: :oauth, else: :api_key),
         api_key: credentials["api_key"],
         access_token: credentials["access_token"],
         chatgpt_account_id: credentials["account_id"]
       }}
    else
      false -> {:error, :not_found}
      error -> error
    end
  end

  defp recover_expired_lease(%{state: "refreshing"} = row) do
    if DateTime.compare(row.lease_expires_at, DateTime.utc_now()) != :gt do
      case Repo.get(Tenant, row.tenant_id, log: false, telemetry_event: nil) do
        %Tenant{status: "active"} = tenant ->
          case OAuthRefresh.refresh(Scope.from_tenant(tenant), row.id,
                 expected_generation: row.generation
               ) do
            {:error, reason} -> {:error, reason}
            _ -> {:error, :refresh_in_progress}
          end

        _ ->
          {:error, :forbidden}
      end
    else
      :ok
    end
  end

  defp recover_expired_lease(_), do: :ok

  @doc "Checks the resolved generation at the last wire boundary without reusing stale credentials."
  def wire_guard(%Resolved{} = resolved) do
    with {:ok, current} <- Providers.fetch_active(resolved.tenant_id, resolved.id),
         :ok <- ready(current),
         true <-
           current.generation == resolved.generation and provider(current) == resolved.provider,
         true <-
           current.auth_mode != "oauth" or
             DateTime.compare(current.access_expires_at, DateTime.utc_now()) == :gt do
      :ok
    else
      _ -> {:error, :stale_generation}
    end
  end

  defp refresh_if_due(%{auth_mode: "oauth"} = row, opts) do
    if DateTime.compare(row.access_expires_at, DateTime.add(DateTime.utc_now(), 60)) == :gt do
      {:ok, row}
    else
      case Repo.get(Tenant, row.tenant_id, log: false, telemetry_event: nil) do
        %Tenant{status: "active"} = tenant ->
          with {:ok, _} <-
                 OAuthRefresh.refresh(
                   Scope.from_tenant(tenant),
                   row.id,
                   Keyword.put(opts, :expected_generation, row.generation)
                 ),
               {:ok, fresh} <- Providers.fetch_active(row.tenant_id, row.id),
               :ok <- ready(fresh) do
            {:ok, fresh}
          end

        _ ->
          {:error, :forbidden}
      end
    end
  end

  defp refresh_if_due(row, _), do: {:ok, row}

  def normalize("api_key", credentials) when is_map(credentials) do
    credentials = stringify(credentials)

    if Map.keys(credentials) == ["api_key"] and secret?(credentials["api_key"]),
      do: {:ok, credentials},
      else: {:error, :invalid_credentials}
  end

  def normalize("oauth", credentials) when is_map(credentials) do
    credentials = stringify(credentials)
    expires = credentials["expires_at"]
    expires = if is_struct(expires, DateTime), do: DateTime.to_iso8601(expires), else: expires
    credentials = Map.put(credentials, "expires_at", expires)

    with true <-
           Enum.sort(Map.keys(credentials)) ==
             ~w(access_token account_id expires_at refresh_token),
         true <- secret?(credentials["access_token"]) and secret?(credentials["refresh_token"]),
         account when is_binary(account) and byte_size(account) in 1..256 <-
           credentials["account_id"],
         {:ok, _, _} <- DateTime.from_iso8601(expires) do
      {:ok, credentials}
    else
      _ -> {:error, :invalid_credentials}
    end
  rescue
    _ -> {:error, :invalid_credentials}
  end

  def normalize(_, _), do: {:error, :invalid_credentials}

  def expiry("api_key", _), do: nil

  def expiry("oauth", credentials) do
    {:ok, expiry, _} = DateTime.from_iso8601(credentials["expires_at"])
    expiry
  end

  def provider(%{provider: "openrouter"}), do: :openrouter
  def provider(%{auth_mode: "oauth"}), do: :openai_codex
  def provider(_), do: :openai

  defp ready(%{enabled: false}), do: {:error, :connection_disabled}
  defp ready(%{state: "refreshing"}), do: {:error, :refresh_in_progress}
  defp ready(%{state: "refresh_uncertain"}), do: {:error, :refresh_uncertain}
  defp ready(%{state: "reconnect_required"}), do: {:error, :reconnect_required}

  defp ready(%{auth_mode: "oauth", state: "ready", account_fingerprint: nil}),
    do: {:error, :verification_required}

  defp ready(%{state: "ready"}), do: :ok
  defp ready(_), do: {:error, :provider_unavailable}
  defp identity_binding(identity), do: identity |> Map.take(@identity_fields) |> stringify()
  defp stringify(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp secret?(value),
    do: is_binary(value) and byte_size(value) in 8..16_384 and String.trim(value) != ""
end
