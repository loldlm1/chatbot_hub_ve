defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Integrations do
  @moduledoc "Owner-configured, fixed-origin trust bindings to native Spree admin."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Scope, Inference.Connections}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration

  @allow_test Application.compile_env(
                :agentic_assistant_platform_ve,
                :allow_provider_test_credentials,
                false
              )
  @fields ~w(binding_id issuer audience store_id client_id key_id public_key encrypted_token)a

  def configure(owner, {:tenant, tenant_id} = scope, attrs) do
    with {:ok, attrs} <- validate(attrs), :ok <- credential_guard() do
      Repo.transaction(
        fn ->
          Connections.authorize_owner!(owner)
          Scope.lock!(scope)

          existing =
            Repo.one(
              from(i in Integration,
                where:
                  i.tenant_id == ^tenant_id and i.issuer == ^attrs.issuer and
                    i.store_id == ^attrs.store_id,
                lock: "FOR UPDATE"
              ),
              log: false
            )

          binding = existing || %Integration{tenant_id: tenant_id}

          changes =
            Map.merge(attrs, %{
              version: binding.version + if(existing, do: 1, else: 0),
              status: "active"
            })

          case binding
               |> Ecto.Changeset.change(changes)
               |> Ecto.Changeset.unique_constraint([:issuer, :store_id])
               |> Repo.insert_or_update(log: false) do
            {:ok, integration} -> public(integration)
            {:error, _} -> Repo.rollback(:admin_integration_conflict)
          end
        end,
        log: false
      )
    end
  end

  def configure(_, _, _), do: {:error, :invalid_admin_integration}

  def validate(attrs) when is_map(attrs) do
    with attrs <- Map.take(attrs, @fields),
         true <- map_size(attrs) == length(@fields),
         true <- origin?(attrs.issuer) and origin?(attrs.audience),
         {:ok, _} <- Ecto.UUID.cast(attrs.binding_id),
         true <- bounded?(attrs.store_id, 200) and String.starts_with?(attrs.store_id, "store_"),
         true <- bounded?(attrs.client_id, 255) and bounded?(attrs.key_id, 100),
         true <- is_binary(attrs.encrypted_token) and byte_size(attrs.encrypted_token) in 32..4096,
         true <- is_binary(attrs.public_key) and byte_size(attrs.public_key) <= 16_384,
         key <- JOSE.JWK.from_pem(attrs.public_key),
         {_, %{"kty" => "RSA", "n" => modulus} = public} <- JOSE.JWK.to_map(key),
         false <- Map.has_key?(public, "d"),
         {:ok, bytes} <- Base.url_decode64(modulus, padding: false),
         true <- byte_size(bytes) >= 256 do
      {:ok, attrs}
    else
      _ -> {:error, :invalid_admin_integration}
    end
  rescue
    _ -> {:error, :invalid_admin_integration}
  end

  def validate(_), do: {:error, :invalid_admin_integration}

  def get(id) when is_binary(id) do
    with :ok <- credential_guard(),
         {:ok, id} <- Ecto.UUID.cast(id),
         %Integration{status: "active"} = integration <- Repo.get(Integration, id, log: false),
         true <-
           Repo.exists?(
             from(t in AgenticAssistantPlatformVe.Tenants.Tenant,
               where: t.id == ^integration.tenant_id and t.status == "active"
             ),
             log: false
           ) do
      {:ok, integration}
    else
      _ -> {:error, :admin_unavailable}
    end
  end

  def get(_), do: {:error, :admin_unavailable}

  def public(integration),
    do:
      Map.take(integration, [
        :id,
        :tenant_id,
        :binding_id,
        :issuer,
        :audience,
        :store_id,
        :status,
        :version
      ])

  def origin?(value) when is_binary(value) and byte_size(value) <= 2048 do
    case URI.parse(value) do
      %URI{scheme: "https", host: host, path: path, userinfo: nil, query: nil, fragment: nil}
      when is_binary(host) and host != "" and path in [nil, ""] ->
        not Regex.match?(~r/[\s\x00-\x1F\x7F]/u, value) and String.downcase(host) == host

      _ ->
        false
    end
  end

  def origin?(_), do: false

  if @allow_test do
    defp credential_guard, do: :ok
  else
    defp credential_guard do
      if AgenticAssistantPlatformVe.Vault.private_key?(),
        do: :ok,
        else: {:error, :private_credentials_key_required}
    end
  end

  defp bounded?(value, max),
    do:
      is_binary(value) and byte_size(value) in 1..max and
        Regex.match?(~r/\A[A-Za-z0-9_.-]+\z/, value)
end
