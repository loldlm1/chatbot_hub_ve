defmodule AgenticAssistantPlatformVeWeb.Api.AdminAssistantControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.AdminFixtures
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.MockClient
  setup :set_mox_global

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :admin_assistant_client)
    runtime = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime)
    Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, MockClient)
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      if previous,
        do:
          Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, previous),
        else: Application.delete_env(:agentic_assistant_platform_ve, :admin_assistant_client)

      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, runtime)
    end)

    scope = scope_fixture()
    fixture = AdminFixtures.staff(scope.tenant_id)

    projection =
      AdminFixtures.projection(
        fixture.integration,
        fixture.session.actor_id,
        fixture.session.delegation_id
      )

    stub(MockClient, :request, fn _, :authorization, _, _, _, _ -> {:ok, projection} end)
    fixture
  end

  test "shopper and missing credentials cannot enter the native admin API", f do
    assert json_response(
             get(secure(), "https://assistant.example.test/api/admin-assistant/session"),
             401
           )["error"] == "admin_authorization_required"

    {:ok, %{raw_token: widget_token}} =
      AgenticAssistantPlatformVe.ApiKeys.create_key(
        AgenticAssistantPlatformVe.Tenants.scope_for_tenant(
          Repo.get!(AgenticAssistantPlatformVe.Tenants.Tenant, f.session.tenant_id)
        ),
        "widget",
        %{name: "widget", scopes: ["widget:chat"]}
      )

    conn =
      secure()
      |> put_req_header("authorization", "Bearer " <> widget_token)
      |> get("https://assistant.example.test/api/admin-assistant/session")

    assert json_response(conn, 401)["error"] == "admin_authorization_required"
  end

  test "current staff can create a private conversation but denied native authorization stops reads",
       f do
    conn =
      secure(f.token)
      |> post("https://assistant.example.test/api/admin-assistant/conversations", %{})

    assert %{"conversation" => %{"id" => id}} = json_response(conn, 201)

    assert json_response(
             secure(f.token)
             |> get("https://assistant.example.test/api/admin-assistant/conversations/" <> id),
             200
           )["messages"] == []

    stub(MockClient, :request, fn _, _, _, _, _, _ -> {:error, :admin_authorization_required} end)

    assert json_response(
             secure(f.token)
             |> get("https://assistant.example.test/api/admin-assistant/conversations/" <> id),
             401
           )["error"] == "admin_authorization_required"
  end

  test "foreign conversations, caller tenant IDs, insecure transport and wrong origins fail closed",
       f do
    foreign = AdminFixtures.staff(scope_fixture().tenant_id)

    assert json_response(
             secure(f.token)
             |> get(
               "https://assistant.example.test/api/admin-assistant/conversations/" <>
                 foreign.conversation.id
             ),
             404
           )["error"] == "not_found"

    conn = secure(f.token) |> get("http://assistant.example.test/api/admin-assistant/session")
    assert json_response(conn, 403)["error"] == "admin_transport_required"

    conn =
      secure(f.token)
      |> put_req_header("origin", "https://attacker.test")
      |> post("https://assistant.example.test/api/admin-assistant/conversations", %{})

    assert json_response(conn, 403)["error"] == "admin_transport_required"
  end

  test "expired local capability renews only with a fresh same-actor Rails assertion", f do
    f.session
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(), -1))
    |> Repo.update!()

    {assertion, claims} = AdminFixtures.assertion(f.integration, f.signing_key)
    projection = AdminFixtures.projection(f.integration, claims["sub"], claims["delegation_id"])

    stub(MockClient, :request, fn _, operation, _, _, _, _
                                  when operation in [:redeem, :authorization] ->
      {:ok, projection}
    end)

    params = %{assertion: assertion, nonce: claims["nonce"], parent_origin: f.integration.issuer}

    conn =
      secure(f.token)
      |> post("https://assistant.example.test/api/admin-assistant/session/renew", params)

    handoff = json_response(conn, 200)
    assert handoff["session_id"] == f.session.id
    assert handoff["connected"] == true

    assert {:error, _} =
             AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions.authenticate(f.token)

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions.authenticate(
               handoff["session_token"]
             )
  end

  test "native OAuth callback is single-use, HTTPS-bound and returns no bearer to the browser",
       f do
    {assertion, claims} = AdminFixtures.assertion(f.integration, f.signing_key)
    projection = AdminFixtures.projection(f.integration, claims["sub"], claims["delegation_id"])
    grant = AdminFixtures.random()

    stub(MockClient, :request, fn _, operation, _, _, _, _ ->
      case operation do
        :token ->
          {:ok, %{"access_token" => grant, "token_type" => "Bearer", "expires_in" => 3600}}

        _ ->
          {:ok, projection}
      end
    end)

    conn =
      secure()
      |> post("https://assistant.example.test/api/admin-assistant/session", %{
        integration_id: f.integration.id,
        assertion: assertion,
        nonce: claims["nonce"],
        parent_origin: f.integration.issuer
      })

    handoff = json_response(conn, 201)

    state =
      handoff["authorize_url"]
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()
      |> Map.fetch!("state")

    query = URI.encode_query(%{state: state, code: "synthetic_code"})

    invalid =
      secure() |> get("http://assistant.example.test/admin-assistant/oauth/callback?" <> query)

    assert response(invalid, 401)

    conn =
      secure()
      |> delete_req_header("origin")
      |> put_req_header("sec-fetch-site", "cross-site")
      |> get("https://assistant.example.test/admin-assistant/oauth/callback?" <> query)

    body = response(conn, 200)
    refute body =~ grant
    refute body =~ handoff["session_token"]
    assert get_resp_header(conn, "cache-control") == ["no-store"]

    assert response(
             secure()
             |> get("https://assistant.example.test/admin-assistant/oauth/callback?" <> query),
             401
           )
  end

  test "logout invalidates the local staff capability", f do
    assert response(
             secure(f.token)
             |> delete("https://assistant.example.test/api/admin-assistant/session"),
             204
           )

    assert json_response(
             secure(f.token) |> get("https://assistant.example.test/api/admin-assistant/session"),
             401
           )
  end

  test "owned run status discovers its pending decision and unresolved effect without payloads",
       f do
    alias AgenticAssistantPlatformVe.AgentRuntime
    alias AgentRuntime.{Admission, Run}
    alias AgentRuntime.Admin.{Approval, Authorization, Effect, EffectLedger}
    owner = {:tenant, f.session.tenant_id}
    assert {:ok, authority} = Authorization.check(f.ref)

    assert {:ok, run} =
             AgentRuntime.enqueue(owner, %{
               profile: "admin",
               admin_conversation_id: f.conversation.id,
               authorization: authority
             })

    assert {:ok, lease} = Admission.claim(owner, run.id)

    approval =
      Repo.insert!(
        %Approval{
          run_id: run.id,
          session_id: f.session.id,
          operation_id: Ecto.UUID.generate(),
          interrupt_id: "discover",
          tool_call_id: "discover",
          manifest_digest: "manifest",
          authority_digest: authority.digest,
          action_digest: String.duplicate("b", 64),
          decision_digest: :crypto.hash(:sha256, "decision"),
          encrypted_payload: "private payload",
          encrypted_native_nonce: "private native nonce",
          expires_at: f.session.expires_at,
          content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
        },
        log: false
      )

    assert {:ok, _} = AgentRuntime.pause(lease, "awaiting_approval")

    conn =
      secure(f.token) |> get("https://assistant.example.test/api/admin-assistant/runs/" <> run.id)

    result = json_response(conn, 200)["run"]
    assert result["approval"]["id"] == approval.id
    refute response(conn, 200) =~ "private"

    effect =
      Repo.insert!(
        %Effect{
          run_id: run.id,
          root_id: run.id,
          approval_id: approval.id,
          operation_id: approval.operation_id,
          action_digest: approval.action_digest
        },
        log: false
      )

    assert {:ok, _} = EffectLedger.unknown(effect.id)

    result =
      json_response(
        secure(f.token)
        |> get("https://assistant.example.test/api/admin-assistant/runs/" <> run.id),
        200
      )["run"]

    assert result["effects"] == [%{"id" => effect.id, "status" => "unknown"}]
    assert Repo.get!(Run, run.id).status == "blocked_unknown"
  end

  defp secure(token \\ nil) do
    conn =
      %{build_conn() | scheme: :https, host: "assistant.example.test", port: 443}
      |> put_req_header("origin", "https://assistant.example.test")
      |> put_req_header("accept", "application/json")

    if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
  end
end
