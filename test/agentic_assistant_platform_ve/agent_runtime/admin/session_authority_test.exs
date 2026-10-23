defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.SessionAuthorityTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.Run
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Integrations, Delegation}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Authorization,
    Integration,
    Sessions,
    StaffSession
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.AdminFixtures

  test "trusted integrations require HTTPS origins, pinned RSA keys and a UUID binding alias" do
    assert {:error, :invalid_admin_integration} = Integrations.validate(%{})
    assert {:error, :invalid_bootstrap} = Delegation.verify(nil, "untrusted", "nonce")
  end

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    :ok
  end

  test "a shopper conversation cannot become a staff-authorized admin run" do
    scope = scope_fixture()
    shopper = chat_session_fixture(scope)

    assert {:error, :admin_session_required} =
             AgentRuntime.enqueue({:tenant, scope.tenant_id}, %{
               profile: "admin",
               chat_session_id: shopper.id
             })

    assert Repo.aggregate(Run, :count) == 0
  end

  test "a pinned signature binds every identity and time claim" do
    scope = scope_fixture()
    %{integration: integration, signing_key: key} = AdminFixtures.integration(scope.tenant_id)
    {token, claims} = AdminFixtures.assertion(integration, key)
    assert {:ok, ^claims} = Delegation.verify(integration, token, claims["nonce"])

    for changes <- [
          %{"iss" => "https://attacker.test"},
          %{"aud" => "https://attacker.test"},
          %{"tenant" => Ecto.UUID.generate()},
          %{"store" => "store_other"},
          %{"surface" => "flutter"},
          %{"client_id" => "other"},
          %{"exp" => System.system_time(:second) + 1000},
          %{"iat" => 0}
        ] do
      {altered, _} =
        AdminFixtures.assertion(integration, key, Map.put(changes, "nonce", claims["nonce"]))

      assert {:error, :invalid_bootstrap} =
               Delegation.verify(integration, altered, claims["nonce"])
    end

    assert {:error, :invalid_bootstrap} =
             Delegation.verify(integration, token, AdminFixtures.random())

    attrs =
      Map.take(
        integration,
        ~w(binding_id issuer audience store_id client_id key_id public_key encrypted_token)a
      )

    assert {:ok, ^attrs} = Integrations.validate(attrs)

    for change <- [
          %{issuer: "http://rails.example.test"},
          %{audience: "https://host.test/path"},
          %{issuer: "https://user@host.test"},
          %{binding_id: "ten_existing"}
        ] do
      assert {:error, :invalid_admin_integration} =
               Integrations.validate(Map.merge(attrs, change))
    end
  end

  test "native public PKCE consent, callback and live authorization retain server-only grants" do
    scope = scope_fixture()
    %{integration: integration, signing_key: key} = AdminFixtures.integration(scope.tenant_id)
    {assertion, claims} = AdminFixtures.assertion(integration, key)

    projection =
      AdminFixtures.projection(integration, claims["sub"], claims["delegation_id"])
      |> Map.put(
        "expires_at",
        DateTime.to_iso8601(DateTime.add(DateTime.truncate(DateTime.utc_now(), :second), 899))
      )

    grant = AdminFixtures.random()

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.scheme == :https

      assert Plug.Conn.get_req_header(conn, "x-assistant-integration-token") == [
               integration.encrypted_token
             ]

      case conn.request_path do
        "/api/v3/admin/store-ve/admin-assistant/delegations/redeem" ->
          Req.Test.json(conn, projection)

        "/oauth/token" ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          params = URI.decode_query(body)
          assert params["resource"] == integration.issuer <> "/api/v3/admin"

          assert params["redirect_uri"] ==
                   integration.audience <> "/admin-assistant/oauth/callback"

          assert byte_size(params["code_verifier"]) >= 43
          Req.Test.json(conn, %{access_token: grant, token_type: "Bearer", expires_in: 3600})

        _ ->
          assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer " <> grant]
          Req.Test.json(conn, projection)
      end
    end)

    opts = [plug: {Req.Test, __MODULE__}]

    assert {:ok, handoff} =
             Sessions.bootstrap(
               integration.id,
               assertion,
               claims["nonce"],
               integration.issuer,
               opts
             )

    params = handoff.authorize_url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert params["code_challenge_method"] == "S256"
    assert params["resource"] == integration.issuer <> "/api/v3/admin"
    refute Map.has_key?(params, "code_verifier")
    assert {:ok, ref} = Sessions.authenticate(handoff.session_token)
    assert {:error, :admin_authorization_required} = Authorization.check(ref, opts)

    assert {:ok, %{connected: true}} =
             Sessions.complete_oauth(
               %{"state" => params["state"], "code" => "synthetic_code"},
               opts
             )

    assert {:error, :admin_authorization_required} =
             Sessions.complete_oauth(%{"state" => params["state"], "code" => "replayed"}, opts)

    assert {:ok, authority} = Authorization.check(ref, opts)
    assert authority.actor_id == claims["sub"]
    assert authority.trace_access == false
    assert {:ok, %{id: conversation_id}} = Sessions.new_conversation(ref, opts)
    assert is_binary(conversation_id)

    %{rows: [[stored]]} =
      Repo.query!(
        "SELECT encrypted_grant FROM agent_admin_sessions WHERE id=$1",
        [Ecto.UUID.dump!(ref.id)],
        log: false
      )

    refute String.contains?(stored, grant)
    refute inspect(Repo.get!(StaffSession, ref.id)) =~ grant
    integration |> change(version: integration.version + 1) |> Repo.update!()
    assert {:error, :admin_authorization_required} = Authorization.check(ref, opts)
  end

  test "denied or foreign native authority cannot be replaced by cached permissions" do
    scope = scope_fixture()
    fixture = AdminFixtures.staff(scope.tenant_id)
    opts = [plug: {Req.Test, __MODULE__}]

    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(
        conn,
        AdminFixtures.projection(
          fixture.integration,
          "admin_user_foreign",
          fixture.session.delegation_id
        )
      )
    end)

    assert {:error, :admin_authorization_required} = Authorization.check(fixture.ref, opts)
    Req.Test.stub(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 403, "denied") end)
    assert {:error, :admin_authorization_required} = Authorization.check(fixture.ref, opts)
    fixture.integration |> change(status: "disabled") |> Repo.update!()
    assert {:error, :admin_authorization_required} = Authorization.check(fixture.ref, opts)
    assert Repo.aggregate(Integration, :count) == 1
  end

  test "a fresh Rails bootstrap renews the same actor conversation and rotates its capability" do
    scope = scope_fixture()
    fixture = AdminFixtures.staff(scope.tenant_id)
    {assertion, claims} = AdminFixtures.assertion(fixture.integration, fixture.signing_key)

    projection =
      AdminFixtures.projection(fixture.integration, claims["sub"], claims["delegation_id"])

    Req.Test.stub(__MODULE__, fn conn -> Req.Test.json(conn, projection) end)
    opts = [plug: {Req.Test, __MODULE__}]

    assert {:ok, handoff} =
             Sessions.renew(
               fixture.ref,
               assertion,
               claims["nonce"],
               fixture.integration.issuer,
               opts
             )

    assert handoff.session_id == fixture.session.id
    assert handoff.connected == true
    assert {:error, :admin_authorization_required} = Sessions.authenticate(fixture.token)
    assert {:ok, fresh_ref} = Sessions.authenticate(handoff.session_token)
    assert {:ok, _} = Authorization.check(fresh_ref, opts)

    assert Repo.get!(AgentRuntime.Admin.Conversation, fixture.conversation.id).session_id ==
             fixture.session.id

    assert {:error, _} =
             Sessions.renew(
               fixture.ref,
               assertion,
               claims["nonce"],
               fixture.integration.issuer,
               opts
             )
  end

  test "native malformed OAuth token types return a bounded denial" do
    assert {:error, :admin_authorization_required} =
             Sessions.complete_oauth(%{"state" => "unknown", "code" => "code"})

    assert Phoenix.Logger.filter_values(%{"assertion" => "sensitive-bootstrap"}) == %{
             "assertion" => "[FILTERED]"
           }
  end
end
