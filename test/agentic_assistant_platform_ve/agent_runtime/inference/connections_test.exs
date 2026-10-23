defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  import AgenticAssistantPlatformVe.OrganizationsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections

  setup do
    owner = operator_fixture()
    token = Accounts.generate_user_session_token(owner)
    %{owner: owner, token: token, tenant: tenant_fixture()}
  end

  test "credentials are encrypted and status projections contain no secrets", ctx do
    assert Code.ensure_loaded?(Connections)
    {:ok, ref} = Connections.owner_session(ctx.token)
    scope = {:tenant, ctx.tenant.id}

    assert {:ok, connection} =
             Connections.put_api_key(ref, scope, :openai, "SYNTHETIC-PRIVATE-KEY")

    assert connection.status == "pending_proof"
    refute inspect(connection) =~ "SYNTHETIC-PRIVATE-KEY"

    [[encrypted]] =
      Repo.query!(
        "SELECT encrypted_credentials FROM agent_provider_connections WHERE id=$1",
        [connection.id],
        log: false
      ).rows

    refute encrypted =~ "SYNTHETIC-PRIVATE-KEY"
    assert {:error, :provider_unverified} = Connections.resolve(scope, :openai)
  end

  test "a revoked session and disabled owner cannot mutate after initial authentication", ctx do
    assert Code.ensure_loaded?(Connections)
    {:ok, ref} = Connections.owner_session(ctx.token)
    Accounts.delete_user_session_token(ctx.token)

    assert {:error, :unauthorized} =
             Connections.put_api_key(ref, {:tenant, ctx.tenant.id}, :openai, "PRIVATE")

    token = Accounts.generate_user_session_token(ctx.owner)
    {:ok, ref} = Connections.owner_session(token)
    Accounts.disable_user(ctx.owner)

    assert {:error, :unauthorized} =
             Connections.put_api_key(ref, {:tenant, ctx.tenant.id}, :openrouter, "PRIVATE")
  end

  test "malformed credential bytes and header injection return bounded errors", ctx do
    {:ok, ref} = Connections.owner_session(ctx.token)

    for key <- [<<255, 254>>, "PRIVATE\r\nInjected: yes", "PRIVATE\0VALUE"] do
      assert {:error, :invalid_provider_configuration} =
               Connections.put_api_key(ref, {:tenant, ctx.tenant.id}, :openai, key)
    end
  end

  test "tenant and organization connections are independent and disconnect is scope-bound", ctx do
    assert Code.ensure_loaded?(Connections)
    {:ok, ref} = Connections.owner_session(ctx.token)
    org = organization_fixture()
    other = tenant_fixture()
    {:ok, connection} = Connections.put_api_key(ref, {:tenant, ctx.tenant.id}, :openai, "PRIVATE")
    assert {:ok, []} = Connections.list(ref, {:organization, org.id})
    assert {:ok, []} = Connections.list(ref, {:tenant, other.id})
    assert {:error, :not_found} = Connections.disconnect(ref, {:tenant, other.id}, connection.id)
    assert {:ok, _} = Connections.disconnect(ref, {:tenant, ctx.tenant.id}, connection.id)

    assert {:error, :provider_unavailable} =
             Connections.resolve({:tenant, ctx.tenant.id}, :openai)
  end

  test "a configured OAuth attempt belongs to one active session and is expiring and single use",
       ctx do
    assert Code.ensure_loaded?(Connections)
    {:ok, ref} = Connections.owner_session(ctx.token)
    scope = {:tenant, ctx.tenant.id}

    assert {:ok, public} =
             Connections.begin_oauth(ref, scope, "http://127.0.0.1:1455/auth/callback")

    params = URI.decode_query(URI.parse(public.authorize_url).query)
    refute Map.has_key?(params, "code_verifier")

    assert {:ok, claimed} =
             Connections.claim_oauth_callback(%{
               "state" => params["state"],
               "code" => "SYNTHETIC",
               "client_id" => "oaiapp_test"
             })

    refute inspect(claimed) =~ "SYNTHETIC"

    assert {:error, :invalid_oauth_callback} =
             Connections.claim_oauth_callback(%{
               "state" => params["state"],
               "code" => "SYNTHETIC",
               "client_id" => "oaiapp_test"
             })
  end
end
