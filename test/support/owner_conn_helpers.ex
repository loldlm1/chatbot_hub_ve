defmodule AgenticAssistantPlatformVeWeb.OwnerConnHelpers do
  @moduledoc false
  import Phoenix.ConnTest
  import Plug.Conn
  @endpoint AgenticAssistantPlatformVeWeb.Endpoint

  def owner_conn, do: build_conn() |> put_private(:plug_skip_csrf_protection, false)

  def owner_login(owner) do
    conn = %{owner_conn() | remote_ip: {127, 1, rem(div(owner.id, 256), 256), rem(owner.id, 256)}}
    page = get(conn, "/owner/login")

    conn =
      page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post("/owner/login", %{
        "email" => owner.email,
        "password" => AgenticAssistantPlatformVe.AccountsFixtures.valid_operator_password(),
        "_csrf_token" => owner_csrf(page)
      })

    owner_page(conn, "/owner/stores")
  end

  def owner_page(conn, path),
    do: conn |> recycle() |> put_private(:plug_skip_csrf_protection, false) |> get(path)

  def owner_form(conn, path, params) do
    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post(path, Map.put(params, "_csrf_token", owner_csrf(conn)))
  end

  def owner_json(conn, path, params) do
    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> put_req_header("accept", "application/json")
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-csrf-token", owner_csrf(conn))
    |> post(path, Jason.encode!(params))
  end

  def owner_csrf(conn) do
    [_, token] = Regex.run(~r/name="_csrf_token"[^>]*value="([^"]+)"/, conn.resp_body)
    token
  end
end
