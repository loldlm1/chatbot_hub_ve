defmodule AgenticAssistantPlatformVeWeb.OwnerSessionControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.{Accounts, Repo}
  alias AgenticAssistantPlatformVe.Accounts.UserToken

  test "login is escaped, no-store and protected by a restrictive policy" do
    conn = get(protected_conn(), "/owner/login")
    body = html_response(conn, 200)
    assert body =~ "Sign in"
    assert body =~ "_csrf_token"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "frame-ancestors 'none'"
    refute policy =~ "unsafe-inline"
  end

  test "anonymous access redirects to owner login" do
    assert get(protected_conn(), "/owner/stores") |> redirected_to() == "/owner/login"
  end

  test "production owner cookies are private, secure and same-site" do
    app = :agentic_assistant_platform_ve
    previous = Application.fetch_env!(app, :owner_console)
    Application.put_env(app, :owner_console, Keyword.put(previous, :secure_cookies, true))
    on_exit(fn -> Application.put_env(app, :owner_console, previous) end)

    conn = get(protected_conn(), "/owner/login")
    [cookie] = get_resp_header(conn, "set-cookie")
    assert cookie =~ "_aapv_owner="
    assert cookie =~ "HttpOnly"
    assert cookie =~ "SameSite=Lax"
    assert cookie =~ "secure"
    assert conn.resp_cookies["_aapv_owner"].max_age == 1_209_600
  end

  test "CSRF-less login is denied without creating a session" do
    user = operator_fixture()

    conn =
      post(protected_conn(), "/owner/login", %{
        email: user.email,
        password: valid_operator_password()
      })

    assert conn.status == 403
    assert Repo.aggregate(UserToken, :count) == 0
    refute conn.resp_body =~ user.email
  end

  test "owner signs in, sees escaped store metadata and logout revokes the database token" do
    user = operator_fixture()
    tenant_fixture(%{name: "<script>private</script>"})
    conn = login(user)
    assert redirected_to(conn) == "/owner/stores"
    token = get_session(conn, :owner_token)
    assert Accounts.get_user_by_session_token(token).id == user.id

    stores =
      conn |> recycle() |> put_private(:plug_skip_csrf_protection, false) |> get("/owner/stores")

    body = html_response(stores, 200)
    assert body =~ "&lt;script&gt;private&lt;/script&gt;"
    refute body =~ "<script>private"
    refute body =~ token
    csrf = csrf(stores)

    logout =
      stores
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/owner/logout", %{_csrf_token: csrf})

    assert redirected_to(logout) == "/owner/login"
    assert Accounts.get_user_by_session_token(token) == nil

    assert conn
           |> recycle()
           |> put_private(:plug_skip_csrf_protection, false)
           |> get("/owner/stores")
           |> redirected_to() == "/owner/login"
  end

  test "disabled owners cannot read the dashboard" do
    user = operator_fixture()
    conn = login(user)
    {:ok, _} = Accounts.disable_user(user)

    assert conn
           |> recycle()
           |> put_private(:plug_skip_csrf_protection, false)
           |> get("/owner/stores")
           |> redirected_to() == "/owner/login"
  end

  test "expired database sessions cannot read the dashboard" do
    user = operator_fixture()
    conn = login(user)

    Repo.get_by!(UserToken, accounts_user_id: user.id)
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    assert conn
           |> recycle()
           |> put_private(:plug_skip_csrf_protection, false)
           |> get("/owner/stores")
           |> redirected_to() == "/owner/login"
  end

  test "a second login revokes the previous token instead of keeping its authority" do
    user = operator_fixture()
    old = login(user)
    token = get_session(old, :owner_token)

    page =
      old |> recycle() |> put_private(:plug_skip_csrf_protection, false) |> get("/owner/login")

    conn =
      page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/owner/login", %{
        email: user.email,
        password: valid_operator_password(),
        _csrf_token: csrf(page)
      })

    assert redirected_to(conn) == "/owner/stores"
    assert Accounts.get_user_by_session_token(token) == nil
    refute get_session(conn, :owner_token) == token

    assert old
           |> recycle()
           |> put_private(:plug_skip_csrf_protection, false)
           |> get("/owner/stores")
           |> redirected_to() == "/owner/login"
  end

  test "owner parser bounds every content type without reflecting the body" do
    conn = protected_conn() |> put_req_header("content-type", "application/json")
    conn = post(conn, "/owner/login", Jason.encode!(%{password: String.duplicate("s", 20_000)}))
    assert conn.status == 413
    refute conn.resp_body =~ "ssssss"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "sign-in never accepts an external return path or unknown form fields" do
    user = operator_fixture()
    conn = login(user, %{return_to: "//outside.example"})
    assert redirected_to(conn) == "/owner/stores"
    page = get(protected_conn(), "/owner/login")

    denied =
      page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/owner/login", %{
        email: user.email,
        password: valid_operator_password(),
        _csrf_token: csrf(page),
        role: "owner"
      })

    assert denied.status == 400
  end

  @tag :query_credentials
  test "login rejects URL credentials even when its body has a valid CSRF token" do
    user = operator_fixture()
    page = get(protected_conn(), "/owner/login")

    path =
      "/owner/login?" <>
        URI.encode_query(%{email: user.email, password: valid_operator_password()})

    conn = page |> recycle() |> put_private(:plug_skip_csrf_protection, false)
    conn = post(conn, path, %{_csrf_token: csrf(page)})
    assert conn.status == 400
    assert Repo.get_by(UserToken, accounts_user_id: user.id) == nil
  end

  defp protected_conn,
    do: Phoenix.ConnTest.build_conn() |> put_private(:plug_skip_csrf_protection, false)

  defp login(user, extra \\ %{}) do
    conn = get(protected_conn(), "/owner/login")

    params =
      Map.merge(
        %{email: user.email, password: valid_operator_password(), _csrf_token: csrf(conn)},
        extra
      )

    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post("/owner/login", params)
  end

  defp csrf(conn) do
    [_, value] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, conn.resp_body)
    value
  end
end
