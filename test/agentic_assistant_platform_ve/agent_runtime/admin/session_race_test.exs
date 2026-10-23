defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.SessionRaceTest.NativeClient do
  @moduledoc false
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Admin.Client
  @impl true
  def request(_, operation, _, _, _, _) do
    fixture = Application.fetch_env!(:agentic_assistant_platform_ve, :admin_session_race_fixture)

    case operation do
      :token ->
        {:ok, %{"access_token" => fixture.grant, "token_type" => "Bearer", "expires_in" => 3600}}

      :authorization ->
        Process.put(:admin_callback_barrier, true)
        {:ok, fixture.projection}

      :redeem ->
        {:ok, fixture.projection}
    end
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.SessionRaceTest do
  use ExUnit.Case, async: false
  @moduletag agent_cluster: true
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.AdminFixtures
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Integration, Sessions, StaffSession}

  test "native callback promotion serializes with revocation on independent connections" do
    assert System.get_env("AGENT_RUNTIME_CLUSTER_TEST_DATABASE_NAME") ==
             "agentic_assistant_platform_ve_test_codex_agent_cluster"

    previous = Application.get_env(:agentic_assistant_platform_ve, :admin_assistant_client)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :admin_assistant_client,
      __MODULE__.NativeClient
    )

    scope = AgenticAssistantPlatformVe.TenantsFixtures.scope_fixture()
    %{integration: integration, signing_key: key} = AdminFixtures.integration(scope.tenant_id)
    {assertion, claims} = AdminFixtures.assertion(integration, key)
    projection = AdminFixtures.projection(integration, claims["sub"], claims["delegation_id"])

    Application.put_env(:agentic_assistant_platform_ve, :admin_session_race_fixture, %{
      projection: projection,
      grant: AdminFixtures.random()
    })

    id = {__MODULE__, make_ref()}

    on_exit(fn ->
      :telemetry.detach(id)
      Application.delete_env(:agentic_assistant_platform_ve, :admin_session_race_fixture)

      if previous,
        do:
          Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, previous),
        else: Application.delete_env(:agentic_assistant_platform_ve, :admin_assistant_client)

      Repo.delete_all(from(s in StaffSession, where: s.integration_id == ^integration.id),
        log: false
      )

      Repo.delete_all(from(i in Integration, where: i.id == ^integration.id), log: false)

      Repo.delete_all(
        from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id == ^scope.tenant_id),
        log: false
      )
    end)

    parent = self()

    :ok =
      :telemetry.attach(
        id,
        [:agentic_assistant_platform_ve, :repo, :query],
        fn _, _, metadata, _ ->
          if Process.get(:admin_callback_barrier) == true and is_binary(metadata.query) and
               String.contains?(metadata.query, "FROM \"agent_admin_sessions\"") and
               String.contains?(metadata.query, "FOR UPDATE") do
            Process.delete(:admin_callback_barrier)
            send(parent, {:after_pending_select, self()})

            receive do
              :continue_callback -> :ok
            after
              5_000 -> raise "callback barrier timed out"
            end
          end
        end,
        nil
      )

    {:ok, handoff} =
      Sessions.bootstrap(integration.id, assertion, claims["nonce"], integration.issuer)

    {:ok, ref} = Sessions.authenticate(handoff.session_token)
    params = handoff.authorize_url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    callback =
      Task.async(fn ->
        Sessions.complete_oauth(%{"state" => params["state"], "code" => "synthetic"})
      end)

    assert_receive {:after_pending_select, callback_pid}, 5_000

    revoke =
      Task.async(fn ->
        result = Sessions.revoke(ref)
        send(parent, :revocation_committed)
        result
      end)

    try do
      refute_receive :revocation_committed, 200
    after
      send(callback_pid, :continue_callback)
    end

    assert {:ok, %{connected: true}} = Task.await(callback, 5_000)
    assert :ok = Task.await(revoke, 5_000)
    session = Repo.get!(StaffSession, ref.id)
    assert session.status == "revoked"
    assert is_nil(session.encrypted_grant)
  end
end
