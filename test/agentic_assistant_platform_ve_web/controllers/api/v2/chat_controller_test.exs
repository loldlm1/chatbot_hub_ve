defmodule AgenticAssistantPlatformVeWeb.Api.V2.ChatControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Chat, Repo}

  setup do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    %{raw_token: token} = widget_key_fixture(scope)
    %{scope: scope, origin: origin, token: token}
  end

  test "widget and exact origin authorize one-time capability creation", ctx do
    response = request(ctx) |> post("/api/v2/chat/conversations", %{}) |> json_response(201)
    assert response["capability"] =~ ~r/\Acvc_[A-Za-z0-9_-]{43}\z/
    id = response["conversation"]["id"]
    assert is_binary(id)

    read =
      request(ctx, response["capability"])
      |> get("/api/v2/chat/conversations/#{id}")
      |> json_response(200)

    refute Map.has_key?(read, "capability")
    refute inspect(read) =~ ctx.token
    refute inspect(read) =~ response["capability"]
    assert read["conversation"]["id"] == id

    assert request(%{ctx | origin: "https://denied.example"})
           |> post("/api/v2/chat/conversations", %{})
           |> json_response(403)
           |> get_in(["error", "code"]) == "origin_not_allowed"

    assert build_conn()
           |> put_req_header("content-type", "application/json")
           |> post("/api/v2/chat/conversations", %{})
           |> json_response(401)
           |> get_in(["error", "code"]) == "unauthorized"
  end

  test "public IDs and a shared widget key never grant another conversation", ctx do
    {:ok, %{session: session, capability: capability}} =
      Chat.create_conversation(ctx.scope, ctx.origin)

    url = "/api/v2/chat/conversations/#{session.public_id}"

    {:ok, %{capability: other_capability}} = Chat.create_conversation(ctx.scope, ctx.origin)

    assert request(ctx, other_capability)
           |> get(url)
           |> json_response(401)
           |> get_in(["error", "code"]) == "invalid_session"

    alternate = origin_fixture(ctx.scope).origin

    assert request(%{ctx | origin: alternate}, capability)
           |> get(url)
           |> json_response(403)
           |> get_in(["error", "code"]) == "origin_not_allowed"

    assert request(ctx) |> get(url) |> json_response(401) |> get_in(["error", "code"]) ==
             "invalid_session"

    other = scope_fixture()
    origin_fixture(other, %{origin: ctx.origin})
    %{raw_token: token} = widget_key_fixture(other)

    assert request(%{ctx | token: token}, capability)
           |> get(url)
           |> json_response(401)
           |> get_in(["error", "code"]) == "invalid_session"
  end

  for denial <- [:key, :origin] do
    @denial denial
    test "open SSE rechecks #{@denial} authority and detaches without cancelling inference",
         ctx do
      {:ok, %{session: session, capability: capability}} =
        Chat.create_conversation(ctx.scope, ctx.origin)

      {:ok, turn, :created} =
        Chat.submit_turn(
          ctx.scope,
          session.public_id,
          ctx.origin,
          "stream_recheck_initial",
          "Hola"
        )

      {:ok, _, _} = Chat.TurnLifecycle.claim(ctx.scope, turn.id)
      owner = self()

      task =
        Task.async(fn ->
          Ecto.Adapters.SQL.Sandbox.allow(Repo, owner, self())

          request(ctx, capability)
          |> register_before_send(fn conn ->
            send(
              owner,
              {:stream_ready, self(), conn.status, get_resp_header(conn, "content-type")}
            )

            conn
          end)
          |> get("/api/v2/chat/conversations/#{session.public_id}/turns/#{turn.public_id}/events")
        end)

      # Admission precedes fresh authorization and initial replay selection.
      # Revoke only after those checks reached the successful SSE response.
      request_pid = task.pid

      assert_receive {:stream_ready, ^request_pid, 200, ["text/event-stream; charset=utf-8"]},
                     2_000

      if @denial == :key do
        {:ok, %{api_key: key}} =
          AgenticAssistantPlatformVe.ApiKeys.verify_token(ctx.token, "widget", ["widget:chat"])

        {:ok, _} = AgenticAssistantPlatformVe.ApiKeys.revoke_key(ctx.scope, key.id)
      else
        origin =
          Enum.find(
            AgenticAssistantPlatformVe.Tenants.list_origins(ctx.scope),
            &(&1.origin == ctx.origin)
          )

        {:ok, _} = AgenticAssistantPlatformVe.Tenants.disable_origin(ctx.scope, origin.id)
      end

      conn = Task.await(task, 3_000)
      assert response(conn, 200) =~ "event: turn.started"
      assert :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
      assert Repo.get!(Chat.Turn, turn.id).status == "running"
      assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
    end
  end

  test "native browser preflight permits configured origins and only the chat header contract",
       ctx do
    headers = "authorization, content-type, x-conversation-capability, last-event-id"

    preflight = fn origin ->
      build_conn()
      |> put_req_header("origin", origin)
      |> put_req_header("access-control-request-method", "POST")
      |> put_req_header("access-control-request-headers", headers)
      |> options("/api/v2/chat/conversations")
    end

    allowed = preflight.(ctx.origin)
    assert response(allowed, 204) == ""
    assert get_resp_header(allowed, "access-control-allow-origin") == [ctx.origin]
    refute get_resp_header(allowed, "access-control-allow-credentials") == ["true"]

    assert preflight.("https://denied-preflight.example")
           |> json_response(403)
           |> get_in(["error", "code"]) == "origin_not_allowed"
  end

  test "acceptance, cancellation and explicit retry are idempotent JSON adapters", ctx do
    {:ok, %{session: session, capability: capability}} =
      Chat.create_conversation(ctx.scope, ctx.origin)

    base = "/api/v2/chat/conversations/#{session.public_id}/turns"
    attrs = %{input: "Contacto qa@example.com", client_turn_id: "http_client_initial"}
    first = request(ctx, capability) |> post(base, attrs) |> json_response(202)
    second = request(ctx, capability) |> post(base, attrs) |> json_response(202)
    assert first["turn"]["id"] == second["turn"]["id"]
    refute inspect(first) =~ "qa@example.com"
    turn = first["turn"]["id"]

    assert request(ctx, capability)
           |> post("#{base}/#{turn}/cancel", %{})
           |> json_response(200)
           |> get_in(["turn", "status"]) == "cancelled"

    assert request(ctx, capability)
           |> post("#{base}/#{turn}/retry", %{retry_key: "http_retry_initial"})
           |> json_response(202)
           |> get_in(["turn", "attempt"]) == 2

    assert length(Chat.list_recent_messages(ctx.scope, session)) == 1

    assert request(ctx, capability)
           |> post(base, Map.put(attrs, :tenant_id, 999))
           |> json_response(400)
           |> get_in(["error", "code"]) == "invalid_request"
  end

  test "expired history stays unavailable and SSE replays committed events without a run", ctx do
    {:ok, %{session: session, capability: capability}} =
      Chat.create_conversation(ctx.scope, ctx.origin)

    {:ok, turn, :created} =
      Chat.submit_turn(ctx.scope, session.public_id, ctx.origin, "http_stream_initial", "Hola")

    {:ok, _} = Chat.cancel_turn(ctx.scope, session.public_id, ctx.origin, turn.public_id)
    path = "/api/v2/chat/conversations/#{session.public_id}/turns/#{turn.public_id}/events"

    streamed =
      request(ctx, capability) |> put_req_header("accept", "text/event-stream") |> get(path)

    assert hd(get_resp_header(streamed, "content-type")) =~ "text/event-stream"
    assert response(streamed, 200) =~ "event: turn.cancelled"
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0

    assert request(ctx, capability)
           |> get(path <> "?cursor=bad")
           |> json_response(400)
           |> get_in(["error", "code"]) == "invalid_cursor"

    Repo.update_all(from(s in Chat.Session, where: s.id == ^session.id),
      set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert request(ctx, capability)
           |> get("/api/v2/chat/conversations/#{session.public_id}")
           |> json_response(410)
           |> get_in(["error", "code"]) == "session_expired"
  end

  defp request(ctx, capability \\ nil) do
    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> put_req_header("origin", ctx.origin)
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")

    if capability, do: put_req_header(conn, "x-conversation-capability", capability), else: conn
  end

  test "PubSub outage cannot retain a permit in the surviving HTTP request owner", ctx do
    {:ok, %{session: session, capability: capability}} =
      Chat.create_conversation(ctx.scope, ctx.origin)

    {:ok, turn, :created} =
      Chat.submit_turn(ctx.scope, session.public_id, ctx.origin, "http_pubsub_outage", "Hola")

    admission = AgenticAssistantPlatformVe.Chat.StreamAdmission
    assert :sys.get_state(admission).global_count == 0
    supervisor = AgenticAssistantPlatformVe.Supervisor

    {id, _, _, _} =
      Enum.find(Supervisor.which_children(supervisor), fn {_, _, _, modules} ->
        Phoenix.PubSub.Supervisor in modules
      end)

    assert :ok = Supervisor.terminate_child(supervisor, id)

    try do
      conn =
        request(ctx, capability)
        |> get("/api/v2/chat/conversations/#{session.public_id}/turns/#{turn.public_id}/events")

      assert conn.status == 500
      assert :sys.get_state(admission).global_count == 0
    after
      {:ok, _} = Supervisor.restart_child(supervisor, id)
    end
  end
end
