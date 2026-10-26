defmodule AgenticAssistantPlatformVe.Providers.RefreshWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Credentials, Model, OAuthRefresh}
  alias AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker
  alias AgenticAssistantPlatformVe.Tenants

  setup do
    assert Code.ensure_loaded?(RefreshWorker)
    :ok
  end

  test "expiry scheduling carries identity and generation only, and stale jobs never dispatch" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, attrs(), credential(3600))
    assert all_enqueued(worker: RefreshWorker) == []
    mark_verified(scope, connection)
    [job] = all_enqueued(worker: RefreshWorker)

    assert job.args == %{
             "tenant_id" => scope.tenant_id,
             "connection_id" => connection.id,
             "generation" => 1
           }

    assert_in_delta DateTime.diff(job.scheduled_at, DateTime.utc_now()), 3540, 3
    assert {:ok, _} = Providers.reconnect(scope, connection.id, %{}, credential(7200))
    assert {:cancel, :stale_generation} = RefreshWorker.perform(job)
    assert length(all_enqueued(worker: RefreshWorker)) == 1
  end

  test "demand refresh persists rotation and schedules the next generation before exposing credentials" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, attrs(), credential(-60))
    mark_verified(scope, connection)
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        Jason.encode!(%{
          "access_token" => access("new"),
          "refresh_token" => "synthetic-rotated-refresh",
          "expires_in" => 3600
        })
      )
    end)

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai_codex,
      model: "gpt-fixture"
    }

    opts = [oauth_http_options: [url: "http://127.0.0.1:#{bypass.port}/oauth/token"]]
    assert {:ok, resolved} = Credentials.resolve(model, opts)
    assert resolved.generation == 2
    assert resolved.access_token == access("new")
    assert :ok = Credentials.wire_guard(resolved)
    assert_enqueued(worker: RefreshWorker, args: %{connection_id: connection.id, generation: 2})
    assert {:ok, _} = Providers.set_enabled(scope, connection.id, false)
    assert {:error, :stale_generation} = Credentials.wire_guard(resolved)
    assert {:error, :connection_disabled} = Credentials.resolve(model, opts)
  end

  test "a current busy lease snoozes but a disabled tenant cancels its durable job" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, attrs(), credential(-60))
    mark_verified(scope, connection)
    [job] = all_enqueued(worker: RefreshWorker)

    Repo.update_all(from(c in Providers.Connection, where: c.id == ^connection.id),
      set: [
        state: "refreshing",
        lease_id: Ecto.UUID.generate(),
        lease_expires_at: DateTime.add(DateTime.utc_now(), 30)
      ]
    )

    assert {:snooze, 2} = RefreshWorker.perform(job)
    {:ok, _} = Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{status: "disabled"})
    assert {:cancel, :forbidden} = RefreshWorker.perform(job)
    assert {:error, :forbidden} = OAuthRefresh.refresh(scope, connection.id)
  end

  defp attrs, do: %{role: "primary", auth_mode: "oauth", model: "gpt-fixture"}

  # This fixture represents an earlier accepted provider verification, without
  # adding a second HTTP request to each scheduling/demand-recovery scenario.
  defp mark_verified(scope, connection) do
    Repo.update_all(from(c in Providers.Connection, where: c.id == ^connection.id),
      set: [account_fingerprint: "synthetic-verified-" <> connection.id]
    )

    {:ok, row} = Providers.fetch_active(scope.tenant_id, connection.id)
    :ok = RefreshWorker.schedule(row)
  end

  defp credential(seconds),
    do: %{
      access_token: access("old"),
      refresh_token: "synthetic-original-refresh",
      account_id: "synthetic-account",
      expires_at: DateTime.add(DateTime.utc_now(), seconds)
    }

  defp access(label) do
    payload =
      Jason.encode!(%{
        "https://api.openai.com/auth" => %{"chatgpt_account_id" => "synthetic-account"},
        "fixture" => label
      })

    "fixture." <> Base.url_encode64(payload, padding: false) <> ".signature"
  end
end
