defmodule AgenticAssistantPlatformVe.Providers.OAuthRefreshTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Connection, Credentials, OAuthRefresh}
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias Ecto.Adapters.SQL.Sandbox

  @attrs %{role: "primary", auth_mode: "oauth", model: "gpt-fixture"}

  setup do
    assert Code.ensure_loaded?(OAuthRefresh)
    :ok
  end

  test "native ReqLLM refresh rotates the encrypted generation with exactly one HTTP request" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    bypass = Bypass.open()

    Bypass.expect_once(bypass, "POST", "/oauth/token", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      form = URI.decode_query(body)
      assert form["refresh_token"] == "synthetic-refresh-old"
      assert form["grant_type"] == "refresh_token"
      reply(conn, 200, refresh_payload("new"))
    end)

    assert {:ok, refreshed} = OAuthRefresh.refresh(scope, connection.id, options(bypass))
    assert refreshed.generation == 2
    assert refreshed.state == "ready"
    assert refreshed.account_fingerprint != nil
    assert {:ok, stored} = Providers.fetch_active(scope.tenant_id, connection.id)
    assert {:ok, secrets} = Credentials.decrypt(stored, stored.encrypted_credentials)
    assert secrets["refresh_token"] == "synthetic-refresh-new"
    refute inspect(refreshed, limit: :infinity) =~ "synthetic-refresh"
    assert {:ok, ^refreshed} = OAuthRefresh.refresh(scope, connection.id, options(bypass))
  end

  test "invalid grant and malformed successful rotations produce bounded recovery states" do
    for {status, body, expected} <- [
          {400,
           %{
             "error" => %{
               "code" => "invalid_grant",
               "message" => "synthetic-sensitive-description"
             }
           }, :reconnect_required},
          {200, %{"access_token" => "synthetic-sensitive-description"}, :refresh_uncertain},
          {401, %{"error" => "synthetic-sensitive-description"}, :refresh_uncertain}
        ] do
      scope = scope_fixture()
      {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
      bypass = Bypass.open()
      Bypass.expect_once(bypass, fn conn -> reply(conn, status, body) end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, ^expected} = OAuthRefresh.refresh(scope, connection.id, options(bypass))
        end)

      refute log =~ "synthetic-sensitive-description"
      assert {:ok, current} = Providers.get(scope, connection.id)
      assert current.state == Atom.to_string(expected)
      assert current.generation == 1
      assert {:error, ^expected} = OAuthRefresh.refresh(scope, connection.id, options(bypass))
      refute inspect(current, limit: :infinity) =~ "synthetic-sensitive-description"
    end
  end

  test "an expired possibly-dispatched lease is fenced without reusing its refresh token" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))

    Repo.update_all(from(c in Connection, where: c.id == ^connection.id),
      set: [
        state: "refreshing",
        lease_id: Ecto.UUID.generate(),
        lease_expires_at: DateTime.add(DateTime.utc_now(), -1)
      ]
    )

    model = %AgenticAssistantPlatformVe.Providers.Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai_codex,
      model: "gpt-fixture"
    }

    assert {:error, :refresh_uncertain} = Credentials.resolve(model)
    assert {:error, :refresh_uncertain} = OAuthRefresh.refresh(scope, connection.id)
    assert {:ok, row} = Providers.fetch_active(scope.tenant_id, connection.id)
    assert row.lease_id == nil
    assert row.state == "refresh_uncertain"
    assert {:error, :refresh_uncertain} = OAuthRefresh.refresh(scope, connection.id)
  end

  test "custom HTTP options cannot bypass the owned guard and known non-dispatch remains usable" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    owner = self()

    adapter = fn request ->
      send(owner, :bypassed_owned_guard)
      {request, %Req.Response{status: 200, body: refresh_payload("forged")}}
    end

    result = OAuthRefresh.refresh(scope, connection.id, oauth_http_options: [adapter: adapter])
    refute_received :bypassed_owned_guard
    assert result == {:error, :not_dispatched}
    assert {:ok, current} = Providers.get(scope, connection.id)
    assert current.state == "verification_required"
    assert current.generation == 1
  end

  test "oversized refresh responses are stopped before decoding or activating rotated credentials" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        Jason.encode!(refresh_payload("oversized")) <> String.duplicate(" ", 100_000)
      )
    end)

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(scope, connection.id, options(bypass))

    assert {:ok, %{generation: 1, state: "refresh_uncertain"}} =
             Providers.get(scope, connection.id)
  end

  test "unsolicited compressed errors remain uncertain without enabling unbounded decompression" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      body =
        Jason.encode!(%{
          "error" => %{"code" => "invalid_grant", "message" => "synthetic-sensitive-description"}
        })

      conn
      |> Plug.Conn.put_resp_header("content-encoding", "gzip")
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(400, :zlib.gzip(body))
    end)

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(scope, connection.id, options(bypass))
  end

  test "hard timeout fences an ambiguous request and never accepts its late rotation" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    owner = self()
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      # Cowboy normally terminates its request process when a timed-out client
      # closes the socket. Keep this deliberate late-response fixture alive until
      # release so Bypass can record its result rather than re-raise :shutdown.
      Process.flag(:trap_exit, true)
      send(owner, {:timed_http, self()})

      receive do
        :release -> reply(conn, 200, refresh_payload("late"))
      after
        5_000 -> flunk("timeout response was not released")
      end
    end)

    started = System.monotonic_time(:millisecond)

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(
               scope,
               connection.id,
               Keyword.put(options(bypass), :timeout, 1_000)
             )

    assert System.monotonic_time(:millisecond) - started < 3_000
    assert_receive {:timed_http, responder}, 5_000
    send(responder, :release)
    assert {:ok, row} = Providers.fetch_active(scope.tenant_id, connection.id)
    assert row.state == "refresh_uncertain"
    assert row.generation == 1
    assert {:ok, original} = Credentials.decrypt(row, row.encrypted_credentials)
    assert original["refresh_token"] == "synthetic-refresh-old"

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(scope, connection.id, options(bypass))

    Bypass.down(bypass)
  end

  test "separate database connections see one committed lease while HTTP runs outside its transaction" do
    {scope, connection} =
      Sandbox.unboxed_run(Repo, fn ->
        scope = scope_fixture()
        {:ok, connection} = Providers.connect(scope, @attrs, credential("single-flight"))
        {scope, connection}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.delete_all(
          from(j in Oban.Job,
            where: fragment("? ->> 'connection_id' = ?", j.args, ^connection.id)
          )
        )

        Repo.delete_all(from(t in Tenant, where: t.id == ^scope.tenant_id))
      end)
    end)

    owner = self()
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      send(owner, {:refresh_http, self()})

      receive do
        :release -> reply(conn, 200, refresh_payload("single-flight-new"))
      after
        5_000 -> flunk("refresh barrier was not released")
      end
    end)

    first =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(owner, {:backend, :first, pid})
          OAuthRefresh.refresh(scope, connection.id, options(bypass))
        end)
      end)

    try do
      assert_receive {:backend, :first, first_backend}, 5_000
      assert_receive {:refresh_http, responder}, 5_000

      second =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
            {pid, OAuthRefresh.refresh(scope, connection.id, options(bypass))}
          end)
        end)

      {second_backend, second_result} = Task.await(second, 5_000)
      refute first_backend == second_backend
      assert second_result == {:error, :refresh_in_progress}
      send(responder, :release)
      assert {:ok, %{generation: 2}} = Task.await(first, 10_000)
    after
      if Process.alive?(first.pid), do: Task.shutdown(first, :brutal_kill)

      Sandbox.unboxed_run(Repo, fn ->
        Repo.delete_all(from(t in Tenant, where: t.id == ^scope.tenant_id))
      end)
    end
  end

  test "caller crash after dispatch leaves a fenced lease and never reuses the rotating token" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    owner = self()
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      Process.flag(:trap_exit, true)
      send(owner, {:crash_http, self()})

      receive do
        :release -> reply(conn, 200, refresh_payload("lost"))
      after
        5_000 -> flunk("crash barrier was not released")
      end
    end)

    {caller, monitor} =
      spawn_monitor(fn -> OAuthRefresh.refresh(scope, connection.id, options(bypass)) end)

    assert_receive {:crash_http, responder}, 5_000
    Process.exit(caller, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^caller, :killed}, 5_000
    send(responder, :release)
    Bypass.down(bypass)
    assert {:ok, %{state: "refreshing", generation: 1}} = Providers.get(scope, connection.id)

    Repo.update_all(from(c in Connection, where: c.id == ^connection.id),
      set: [lease_expires_at: DateTime.add(DateTime.utc_now(), -1)]
    )

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(scope, connection.id, options(bypass))

    assert {:error, :refresh_uncertain} =
             OAuthRefresh.refresh(scope, connection.id, options(bypass))
  end

  test "failed persistence after rotation cannot activate credentials or retry the consumed token" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    other = scope_fixture()

    {:ok, conflicting} =
      Providers.connect(other, %{role: "primary", auth_mode: "api_key", model: "gpt-fixture"}, %{
        api_key: "synthetic-conflicting-secret"
      })

    fingerprint =
      :crypto.hash(:sha256, "openai/oauth/synthetic-account") |> Base.encode16(case: :lower)

    Repo.update_all(from(c in Connection, where: c.id == ^conflicting.id),
      set: [account_fingerprint: fingerprint]
    )

    bypass = Bypass.open()
    Bypass.expect_once(bypass, fn conn -> reply(conn, 200, refresh_payload("unpersisted")) end)

    job = %Oban.Job{
      args: %{"tenant_id" => scope.tenant_id, "connection_id" => connection.id, "generation" => 1}
    }

    assert {:snooze, delay} =
             AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker.perform(
               job,
               options(bypass)
             )

    assert delay in 1..31

    assert {:ok, row} = Providers.fetch_active(scope.tenant_id, connection.id)
    assert row.state == "refreshing"
    assert row.generation == 1
    assert {:ok, original} = Credentials.decrypt(row, row.encrypted_credentials)
    assert original["refresh_token"] == "synthetic-refresh-old"

    Repo.update_all(from(c in Connection, where: c.id == ^connection.id),
      set: [lease_expires_at: DateTime.add(DateTime.utc_now(), -1)]
    )

    model = %AgenticAssistantPlatformVe.Providers.Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai_codex,
      model: "gpt-fixture"
    }

    assert {:error, :refresh_uncertain} = Credentials.resolve(model)

    assert {:cancel, :refresh_uncertain} =
             AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker.perform(job)
  end

  test "a late refresh cannot overwrite a reconnect that advanced its generation" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, credential("old"))
    owner = self()
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      send(owner, {:refresh_http, self()})

      receive do
        :release -> reply(conn, 200, refresh_payload("stale"))
      after
        5_000 -> flunk("refresh barrier was not released")
      end
    end)

    task = Task.async(fn -> OAuthRefresh.refresh(scope, connection.id, options(bypass)) end)

    try do
      assert_receive {:refresh_http, responder}, 5_000

      assert {:ok, replacement} =
               Providers.reconnect(scope, connection.id, %{}, credential("reconnected", 3600))

      send(responder, :release)
      assert {:error, :stale_generation} = Task.await(task, 10_000)
      assert {:ok, ^replacement} = Providers.get(scope, connection.id)
      assert {:ok, row} = Providers.fetch_active(scope.tenant_id, connection.id)
      assert {:ok, secrets} = Credentials.decrypt(row, row.encrypted_credentials)
      assert secrets["refresh_token"] == "synthetic-refresh-reconnected"
    after
      if Process.alive?(task.pid), do: Task.shutdown(task, :brutal_kill)
    end
  end

  defp credential(label, seconds \\ -60) do
    %{
      access_token: access(label),
      refresh_token: "synthetic-refresh-" <> label,
      account_id: "synthetic-account",
      expires_at: DateTime.add(DateTime.utc_now(), seconds)
    }
  end

  defp access(label) do
    claims = %{
      "https://api.openai.com/auth" => %{"chatgpt_account_id" => "synthetic-account"},
      "fixture" => label
    }

    "fixture." <> Base.url_encode64(Jason.encode!(claims), padding: false) <> ".signature"
  end

  defp refresh_payload(label) do
    %{
      "access_token" => access(label),
      "refresh_token" => "synthetic-refresh-" <> label,
      "expires_in" => 3600
    }
  end

  defp reply(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end

  defp options(bypass),
    do: [oauth_http_options: [url: "http://127.0.0.1:#{bypass.port}/oauth/token"], timeout: 5_000]
end
