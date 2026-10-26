defmodule AgenticAssistantPlatformVeWeb.Plugs.ChatAuthTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.Repo

  setup do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    ip = {127, 99, 0, rem(System.unique_integer([:positive]), 250) + 1}
    conn = %{build_conn() | remote_ip: ip} |> put_req_header("content-type", "application/json")
    %{scope: scope, origin: origin, conn: conn}
  end

  test "configured browser origins can inspect bounded parser failures", %{
    origin: origin,
    conn: base
  } do
    for {media, body, status} <- [
          {"application/json", "{", 400},
          {"text/plain", "opaque", 415},
          {"application/json", String.duplicate(" ", 16_385), 413}
        ] do
      conn =
        base
        |> put_req_header("origin", origin)
        |> put_req_header("content-type", media)
        |> post("/api/v2/chat/conversations", body)

      assert conn.status == status
      assert get_resp_header(conn, "access-control-allow-origin") == [origin]
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end

  test "allowed browser origin can read credential denials and auth throttling", %{
    origin: origin,
    conn: base
  } do
    for n <- 1..6 do
      conn = base |> put_req_header("origin", origin) |> post("/api/v2/chat/conversations", %{})
      assert conn.status == if(n <= 5, do: 401, else: 429)
      assert get_resp_header(conn, "access-control-allow-origin") == [origin]

      assert get_resp_header(conn, "access-control-expose-headers") == [
               "retry-after, x-request-id"
             ]

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
    end
  end

  test "unconfigured or malformed origins receive no CORS permission", %{conn: base} do
    for origin <- ["https://not-configured.example", "https://invalid.example/path"] do
      conn = base |> put_req_header("origin", origin) |> post("/api/v2/chat/conversations", %{})
      assert conn.status == 401
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end
  end
end
