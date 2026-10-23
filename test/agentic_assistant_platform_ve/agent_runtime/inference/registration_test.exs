defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.RegistrationTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.Accounts

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    Registration,
    ProviderConnection
  }

  defmodule Client do
    def exchange(claim) do
      if fun = Process.get(:after_exchange), do: fun.()
      key = Process.get(:identity_key)

      claims = %{
        "iss" => "https://auth.openai.com",
        "aud" => claim.client_id,
        "sub" => Process.get(:identity_subject, "account-one"),
        "nonce" => claim.authorization.nonce,
        "exp" => System.system_time(:second) + 300,
        "iat" => System.system_time(:second)
      }

      {_, token} =
        key |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "test"}, claims) |> JOSE.JWS.compact()

      {:ok,
       %{
         "access_token" => "ACCESS-PRIVATE",
         "refresh_token" => "REFRESH-PRIVATE",
         "id_token" => token,
         "token_type" => "Bearer",
         "expires_in" => 3600,
         "scope" => "openid resource.invoke chatgpt.tokens.use.direct"
       }}
    end

    def jwks do
      {_, public} = JOSE.JWK.to_public_map(Process.get(:identity_key))
      {:ok, %{"keys" => [public]}}
    end

    def refresh(_credentials), do: Process.get(:refresh_result, {:error, :oauth_unavailable})
    def models(_credentials), do: {:ok, []}
  end

  setup do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    Process.put(:identity_key, %{key | fields: %{"kid" => "test"}})
    owner = operator_fixture()
    token = Accounts.generate_user_session_token(owner)
    {:ok, ref} = Connections.owner_session(token)
    %{owner: owner, token: token, ref: ref, scope: {:tenant, tenant_fixture().id}}
  end

  defp callback(ctx) do
    {:ok, public} =
      Connections.begin_oauth(ctx.ref, ctx.scope, "http://127.0.0.1:1455/auth/callback")

    state = URI.decode_query(URI.parse(public.authorize_url).query)["state"]
    %{"state" => state, "code" => "ONE-USE", "client_id" => "oaiapp_test"}
  end

  test "verified identity persists encrypted pending proof and callback cannot replay", ctx do
    params = callback(ctx)
    assert {:ok, connection} = Registration.complete(params, Client)
    assert connection.status == "pending_proof"
    refute inspect(connection) =~ "PRIVATE"
    stored = Repo.get!(ProviderConnection, connection.id)
    assert Jason.decode!(stored.encrypted_credentials)["subject"] == "account-one"
    assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai)
    assert {:error, :invalid_oauth_callback} = Registration.complete(params, Client)
  end

  test "logout during exchange fences credential persistence", ctx do
    params = callback(ctx)
    Process.put(:after_exchange, fn -> Accounts.delete_user_session_token(ctx.token) end)
    assert {:error, :unauthorized} = Registration.complete(params, Client)
    assert Repo.aggregate(ProviderConnection, :count) == 0
  end

  test "replacing a connection during exchange cannot restore older credentials", ctx do
    params = callback(ctx)

    Process.put(:after_exchange, fn ->
      Connections.put_api_key(ctx.ref, ctx.scope, :openai, "NEW-EXPLICIT-KEY")
    end)

    assert {:error, :stale_provider_registration} = Registration.complete(params, Client)
    assert [%{auth_mode: "api_key"}] = elem(Connections.list(ctx.ref, ctx.scope), 1)
  end

  test "ambiguous rotating refresh fences the registration and requires reauthorization", ctx do
    assert {:ok, connection} = Registration.complete(callback(ctx), Client)
    assert {:error, :reauthorization_required} = Registration.refresh(ctx.scope, Client)
    assert Repo.get!(ProviderConnection, connection.id).status == "reauthorization_required"
    assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai)
  end

  test "an abandoned rotating refresh expires into reauthorization and fences late completion",
       ctx do
    {:ok, connection} = Registration.complete(callback(ctx), Client)
    assert {:ok, claim} = Connections.claim_refresh(ctx.scope)
    assert {:error, :refresh_in_progress} = Connections.claim_refresh(ctx.scope)

    Repo.get!(ProviderConnection, connection.id)
    |> Ecto.Changeset.change(refresh_until: DateTime.add(DateTime.utc_now(), -1))
    |> Repo.update!()

    assert {:error, :reauthorization_required} = Connections.claim_refresh(ctx.scope)
    assert Repo.get!(ProviderConnection, connection.id).status == "reauthorization_required"

    assert {:error, :stale_provider_registration} =
             Connections.finish_refresh(claim, {:error, :oauth_unavailable})
  end
end
