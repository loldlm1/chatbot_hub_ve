defmodule AgenticAssistantPlatformVeWeb.OwnerPreviewControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import AgenticAssistantPlatformVeWeb.OwnerConnHelpers
  alias AgenticAssistantPlatformVe.{Accounts, Chat, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle

  setup do
    owner = operator_fixture()
    scope = scope_fixture()
    origin = @endpoint.url()
    {:ok, _} = Tenants.add_origin(scope, %{origin: origin})
    page = owner_login(owner)
    base = "/owner/stores/#{scope.tenant_public_id}/preview/conversations"
    %{owner: owner, scope: scope, origin: origin, page: page, csrf: owner_csrf(page), base: base}
  end

  defp request(ctx, conn, method, suffix, body \\ %{}) do
    conn = conn |> recycle() |> put_private(:plug_skip_csrf_protection, false)

    conn =
      conn |> put_req_header("accept", "application/json") |> put_req_header("origin", ctx.origin)

    if method == :get do
      get(conn, ctx.base <> suffix)
    else
      conn
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-csrf-token", ctx.csrf)
      |> post(ctx.base <> suffix, Jason.encode!(body))
    end
  end

  test "creation binds one private cookie slot without browser capability or inference", ctx do
    conn = request(ctx, ctx.page, :post, "")
    data = json_response(conn, 201)
    assert Map.keys(data) == ["conversation"]
    slot = get_session(conn, :owner_preview)
    assert slot["tenant_public_id"] == ctx.scope.tenant_public_id
    assert slot["conversation_public_id"] == data["conversation"]["id"]
    assert byte_size(slot["capability"]) == 47
    refute conn.resp_body =~ "cvc_"
    assert Enum.all?(get_resp_header(conn, "set-cookie"), &(byte_size(&1) < 4096))
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
    assert Repo.aggregate(Oban.Job, :count) == 0
    read = request(ctx, conn, :get, "/" <> data["conversation"]["id"])
    assert json_response(read, 200)["messages"] == []
  end

  test "caller-supplied capabilities and IDs cannot bind a shopper conversation", ctx do
    {:ok, foreign} = Chat.create_conversation(ctx.scope, ctx.origin)
    conn = request(ctx, ctx.page, :post, "")
    read = conn |> recycle() |> put_req_header("x-conversation-capability", foreign.capability)
    read = request(ctx, read, :get, "/" <> foreign.session.public_id)
    assert json_response(read, 409)["error"]["code"] == "preview_changed"

    rejected =
      request(ctx, ctx.page, :post, "", %{"conversation_id" => foreign.session.public_id})

    assert json_response(rejected, 400)["error"]["code"] == "invalid_request"
  end

  test "slot replacement requires explicit recreation; an older cookie is not server revocation",
       ctx do
    first = request(ctx, ctx.page, :post, "")
    first_id = json_response(first, 201)["conversation"]["id"]
    second = request(ctx, first, :post, "")
    second_id = json_response(second, 201)["conversation"]["id"]
    refute first_id == second_id

    assert json_response(request(ctx, second, :get, "/" <> first_id), 409)["error"]["code"] ==
             "preview_changed"

    assert json_response(request(ctx, first, :get, "/" <> first_id), 200)["conversation"]["id"] ==
             first_id
  end

  test "tenant switch cannot reuse the selected preview binding", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    other = scope_fixture()
    {:ok, _} = Tenants.add_origin(other, %{origin: ctx.origin})
    wrong = %{ctx | base: "/owner/stores/#{other.tenant_public_id}/preview/conversations"}

    assert json_response(request(wrong, conn, :get, "/" <> id), 409)["error"]["code"] ==
             "preview_changed"

    assert json_response(
             request(wrong, conn, :post, "/" <> id <> "/turns", %{
               "input" => "Hola",
               "client_turn_id" => "cross_tenant_test"
             }),
             409
           )
  end

  test "owner send is idempotent and turn URLs remain protected; cancel and retry are explicit",
       ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]

    input = %{
      "input" => "Synthetic owner preview",
      "client_turn_id" => "owner_preview_idempotent"
    }

    sent = request(ctx, conn, :post, "/#{id}/turns", input)
    turn = json_response(sent, 202)["turn"]
    assert String.starts_with?(turn["events"], ctx.base <> "/#{id}/turns/")
    again = request(ctx, conn, :post, "/#{id}/turns", input)
    assert json_response(again, 202)["turn"]["id"] == turn["id"]
    assert Repo.aggregate(Chat.Turn, :count) == 1
    cancelled = request(ctx, conn, :post, "/#{id}/turns/#{turn["id"]}/cancel")
    assert json_response(cancelled, 200)["turn"]["status"] == "cancelled"

    retry =
      request(ctx, conn, :post, "/#{id}/turns/#{turn["id"]}/retry", %{
        "retry_key" => "owner_explicit_retry"
      })

    assert json_response(retry, 202)["turn"]["attempt"] == 2
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end

  test "foreign turn IDs and unexpected read fields are denied", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    {:ok, other} = Chat.create_conversation(ctx.scope, ctx.origin)

    {:ok, turn, :created} =
      Chat.submit_turn(
        ctx.scope,
        other.session.public_id,
        ctx.origin,
        "other_turn_owner_test",
        "Hola"
      )

    denied = request(ctx, conn, :post, "/#{id}/turns/#{turn.public_id}/cancel")
    assert json_response(denied, 404)
    assert Chat.get_turn(ctx.scope, turn.public_id).status == "queued"
    assert json_response(request(ctx, conn, :get, "/#{id}?tenant_id=123"), 400)
  end

  test "revoked owner sessions deny preview access",
       ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    token = get_session(conn, :owner_token)
    Accounts.delete_user_session_token(token)
    assert json_response(request(ctx, conn, :get, "/#{id}"), 401)
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end

  test "disabled owners cannot read or send through an existing preview", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    {:ok, _} = Accounts.disable_user(ctx.owner)
    assert json_response(request(ctx, conn, :get, "/#{id}"), 401)

    assert json_response(
             request(ctx, conn, :post, "/#{id}/turns", %{
               "input" => "Hola",
               "client_turn_id" => "disabled_owner_preview"
             }),
             401
           )

    assert Repo.aggregate(Chat.Turn, :count) == 0
  end

  test "suspending the selected tenant denies an existing preview", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    {:ok, _} = ctx.scope.tenant_id |> Tenants.get_tenant!() |> Tenants.disable_tenant()

    assert json_response(request(ctx, conn, :get, "/#{id}"), 403)["error"]["code"] ==
             "tenant_inactive"

    assert json_response(request(ctx, conn, :post, ""), 403)
  end

  test "disabling the registered dashboard origin denies existing capability access", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    origin = Enum.find(Tenants.list_origins(ctx.scope), &(&1.origin == ctx.origin))
    {:ok, _} = Tenants.disable_origin(ctx.scope, origin.id)

    assert json_response(request(ctx, conn, :get, "/#{id}"), 403)["error"]["code"] ==
             "origin_not_allowed"

    assert json_response(request(ctx, conn, :post, ""), 403)
  end

  test "absent binding and SSE authentication failures stay closed JSON", ctx do
    assert json_response(request(ctx, ctx.page, :get, "/chat_sess_missing"), 409)["error"]["code"] ==
             "preview_changed"

    conn =
      build_conn()
      |> put_req_header("accept", "text/event-stream")
      |> get(ctx.base <> "/chat_sess_missing/turns/chat_turn_missing/events")

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
    assert get_resp_header(conn, "location") == []
  end

  test "expiry returns gone and never restores inference", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]
    session = Chat.get_session_by_public_id(ctx.scope, id)

    session
    |> Ecto.Changeset.change(
      expires_at: DateTime.utc_now() |> DateTime.add(-1, :second) |> DateTime.truncate(:second)
    )
    |> Repo.update!()

    assert json_response(request(ctx, conn, :get, "/#{id}"), 410)["error"]["code"] ==
             "session_expired"
  end

  test "native CSRF and exact canonical origin remain mandatory", ctx do
    bad_origin = %{ctx | origin: "https://foreign.example.test"}
    assert json_response(request(bad_origin, ctx.page, :post, ""), 403)

    no_csrf =
      ctx.page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> put_req_header("origin", ctx.origin)
      |> put_req_header("accept", "application/json")
      |> put_req_header("content-type", "application/json")
      |> post(ctx.base, "{}")

    assert json_response(no_csrf, 403)
    assert Repo.aggregate(Chat.Session, :count) == 0
  end

  test "terminal replay is safe and does not create a second job", ctx do
    conn = request(ctx, ctx.page, :post, "")
    id = json_response(conn, 201)["conversation"]["id"]

    sent =
      request(ctx, conn, :post, "/#{id}/turns", %{
        "input" => "Hola",
        "client_turn_id" => "owner_replay_fixture"
      })

    turn_id = json_response(sent, 202)["turn"]["id"]
    turn = Chat.get_turn(ctx.scope, turn_id)
    {:ok, running, _} = TurnLifecycle.claim(ctx.scope, turn.id)
    :ok = Chat.append_event(ctx.scope, running, %{type: :delta, text: "Respuesta sintética"})
    {:ok, _} = Chat.cancel_turn(ctx.scope, id, ctx.origin, turn_id)
    jobs = Repo.aggregate(Oban.Job, :count)
    events = request(ctx, conn, :get, "/#{id}/turns/#{turn_id}/events?attempt=1")
    assert events.status == 200
    assert events.resp_body =~ "text.delta"
    assert events.resp_body =~ "turn.cancelled"
    refute events.resp_body =~ "cvc_"
    assert Repo.aggregate(Oban.Job, :count) == jobs
  end
end
