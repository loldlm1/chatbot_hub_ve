defmodule AgenticAssistantPlatformVeWeb.OwnerPreviewStreamTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import AgenticAssistantPlatformVeWeb.OwnerConnHelpers
  alias AgenticAssistantPlatformVe.{Accounts, Chat, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle

  defmodule SandboxEndpoint do
    def init(owner), do: owner

    def call(conn, owner) do
      Ecto.Adapters.SQL.Sandbox.allow(Repo, owner, self())
      AgenticAssistantPlatformVeWeb.Endpoint.call(conn, [])
    end
  end

  setup do
    scope = scope_fixture()
    origin = @endpoint.url()
    {:ok, allowed} = Tenants.add_origin(scope, %{origin: origin})
    owner = operator_fixture()
    page = owner_login(owner)
    path = "/owner/stores/#{scope.tenant_public_id}/preview/conversations"

    created =
      page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> put_req_header("accept", "application/json")
      |> put_req_header("origin", origin)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-csrf-token", owner_csrf(page))
      |> post(path, "{}")

    id = json_response(created, 201)["conversation"]["id"]

    {:ok, turn, :created} =
      Chat.submit_owner_turn(
        owner,
        scope,
        id,
        origin,
        "owner_stream_fixture",
        "Synthetic preview"
      )

    {:ok, running, _} = TurnLifecycle.claim(scope, turn.id)

    server =
      start_supervised!(
        {Bandit, plug: {SandboxEndpoint, self()}, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    [set_cookie] = get_resp_header(created, "set-cookie")
    cookie = set_cookie |> String.split(";", parts: 2) |> hd()

    %{
      scope: scope,
      owner: owner,
      allowed: allowed,
      token: get_session(created, :owner_token),
      running: running,
      id: id,
      cookie: cookie,
      url: "http://127.0.0.1:#{port}" <> path <> "/#{id}/turns/#{turn.public_id}/events?attempt=1"
    }
  end

  defp reader(ctx) do
    parent = self()

    task =
      Task.async(fn ->
        Req.get(ctx.url,
          headers: [{"cookie", ctx.cookie}, {"accept", "text/event-stream"}],
          retry: false,
          decode_body: false,
          receive_timeout: 35_000,
          into: fn {:data, data}, acc ->
            send(parent, {:preview_chunk, data})
            {:cont, acc}
          end
        )
      end)

    assert_receive {:preview_chunk, data}, 5_000
    assert data =~ "turn.started"
    task
  end

  test "revoking the database owner session closes an already streaming request", ctx do
    task = reader(ctx)
    Accounts.delete_user_session_token(ctx.token)
    assert {:ok, %{status: 200}} = Task.await(task, 5_000)
    assert Chat.get_turn(ctx.scope, ctx.running.public_id).status == "running"
    assert :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end

  test "origin revocation is rechecked during replay without cancelling inference", ctx do
    task = reader(ctx)
    {:ok, _} = Tenants.disable_origin(ctx.scope, ctx.allowed.id)
    assert {:ok, %{status: 200}} = Task.await(task, 5_000)
    assert Chat.get_turn(ctx.scope, ctx.running.public_id).status == "running"
    assert :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
  end

  @tag timeout: 45_000
  test "healthy owner stream has the same bounded EOF and shared admission as public replay",
       ctx do
    started = System.monotonic_time(:millisecond)
    task = reader(ctx)
    assert {:ok, %{status: 200}} = Task.await(task, 33_000)
    elapsed = System.monotonic_time(:millisecond) - started
    assert elapsed >= 28_000 and elapsed < 33_000
    assert Chat.get_turn(ctx.scope, ctx.running.public_id).status == "running"
    assert :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end
end
