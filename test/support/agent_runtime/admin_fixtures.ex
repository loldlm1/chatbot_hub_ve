defmodule AgenticAssistantPlatformVe.AgentRuntime.AdminFixtures do
  @moduledoc false
  alias AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Conversation,
    Integration,
    Sessions,
    StaffSession
  }

  def integration(tenant_id) do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    {_, pem} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_pem()

    value =
      Repo.insert!(
        %Integration{
          tenant_id: tenant_id,
          binding_id: Ecto.UUID.generate(),
          issuer: "https://rails.example.test",
          audience: "https://assistant.example.test",
          store_id: "store_#{System.unique_integer([:positive])}",
          client_id: "client_test",
          key_id: "test-key",
          public_key: pem,
          encrypted_token: random()
        },
        log: false
      )

    %{integration: value, signing_key: key}
  end

  def staff(tenant_id) do
    %{integration: integration, signing_key: signing_key} = integration(tenant_id)
    token = random()

    session =
      Repo.insert!(
        %StaffSession{
          tenant_id: tenant_id,
          integration_id: integration.id,
          integration_version: integration.version,
          actor_id: "admin_user_test",
          store_id: integration.store_id,
          delegation_id: Ecto.UUID.generate(),
          token_digest: hash(token),
          bootstrap_digest: hash(random()),
          encrypted_grant: Jason.encode!(%{"access_token" => random()}),
          permissions: ["read_products", "read_stock", "write_settings"],
          authority_digest: String.duplicate("a", 64),
          status: "ready",
          expires_at: DateTime.add(DateTime.utc_now(), 900),
          grant_expires_at: DateTime.add(DateTime.utc_now(), 900)
        },
        log: false
      )

    conversation =
      Repo.insert!(%Conversation{tenant_id: tenant_id, session_id: session.id}, log: false)

    %{
      integration: integration,
      signing_key: signing_key,
      session: session,
      conversation: conversation,
      token: token,
      ref: %Sessions.Ref{id: session.id, digest: session.token_digest}
    }
  end

  def projection(integration, actor, delegation_id) do
    %{
      "delegation_id" => delegation_id,
      "tenant_public_id" => integration.binding_id,
      "actor_id" => actor,
      "store_id" => integration.store_id,
      "expires_at" => DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 899)),
      "permissions" => ["read_products", "read_stock", "write_settings"],
      "read_agent_runtime_traces" => false,
      "authority_digest" => String.duplicate("a", 64)
    }
  end

  def enqueue(scope) do
    fixture = staff(elem(scope, 1))

    authority = %AgenticAssistantPlatformVe.AgentRuntime.Admin.Authorization.Authority{
      session_id: fixture.session.id,
      tenant_id: fixture.session.tenant_id
    }

    {:ok, run} =
      AgenticAssistantPlatformVe.AgentRuntime.enqueue(
        scope,
        %{
          profile: "admin",
          admin_conversation_id: fixture.conversation.id,
          authorization: authority
        }
      )

    Map.put(fixture, :run, run)
  end

  def connect(owner_scope) do
    operator = AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture()

    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
      Connections,
      ProviderConnection,
      ProfileProof
    }

    {:ok, owner} =
      Connections.owner_session(
        AgenticAssistantPlatformVe.Accounts.generate_user_session_token(operator)
      )

    {:ok, public} =
      Connections.put_api_key(owner, owner_scope, :openai, "SYNTHETIC-ADMIN-TEST-KEY")

    connection = Repo.get!(ProviderConnection, public.id)

    selection = %{
      "model" => "synthetic/admin",
      "reasoning" => "medium",
      "context_window" => 131_072
    }

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"admin" => selection},
      proofs: %{"admin" => proof}
    )
    |> Repo.update!()
  end

  def assertion(integration, signing_key, changes \\ %{}) do
    now = System.system_time(:second)

    claims =
      Map.merge(
        %{
          "iss" => integration.issuer,
          "aud" => integration.audience,
          "origin" => integration.issuer,
          "surface" => "spree_admin",
          "tenant" => integration.binding_id,
          "store" => integration.store_id,
          "client_id" => integration.client_id,
          "sub" => "admin_user_test",
          "delegation_id" => Ecto.UUID.generate(),
          "jti" => Ecto.UUID.generate(),
          "nonce" => random(),
          "iat" => now,
          "exp" => now + 60
        },
        changes
      )

    {_, token} =
      JOSE.JWT.sign(signing_key, %{"alg" => "RS256", "kid" => integration.key_id}, claims)
      |> JOSE.JWS.compact()

    {token, claims}
  end

  def random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  defp hash(value), do: :crypto.hash(:sha256, value)
end
