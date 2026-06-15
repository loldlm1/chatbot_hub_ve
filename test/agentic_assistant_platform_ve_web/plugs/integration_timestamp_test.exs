defmodule AgenticAssistantPlatformVeWeb.Plugs.IntegrationTimestampTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVeWeb.Plugs.IntegrationTimestamp

  test "accepts ISO8601 and unix timestamps inside the configured replay window", %{conn: conn} do
    now = DateTime.utc_now(:second)

    conn =
      conn
      |> put_req_header("x-agentic-assistant-platform-timestamp", DateTime.to_iso8601(now))
      |> IntegrationTimestamp.call(tolerance_seconds: 300)

    refute conn.halted
    assert conn.assigns.integration_request_timestamp == now

    unix_conn =
      build_conn()
      |> put_req_header(
        "x-agentic-assistant-platform-timestamp",
        now |> DateTime.to_unix() |> Integer.to_string()
      )
      |> IntegrationTimestamp.call(tolerance_seconds: 300)

    refute unix_conn.halted
  end

  test "rejects missing, malformed, stale, and future timestamps", %{conn: conn} do
    assert conn |> IntegrationTimestamp.call(tolerance_seconds: 300) |> response(400) =~
             "missing_timestamp"

    assert build_conn()
           |> put_req_header("x-agentic-assistant-platform-timestamp", "not-a-time")
           |> IntegrationTimestamp.call(tolerance_seconds: 300)
           |> response(400) =~ "invalid_timestamp"

    stale = DateTime.utc_now(:second) |> DateTime.add(-600, :second)

    assert build_conn()
           |> put_req_header("x-agentic-assistant-platform-timestamp", DateTime.to_iso8601(stale))
           |> IntegrationTimestamp.call(tolerance_seconds: 300)
           |> response(401) =~ "stale_timestamp"

    future = DateTime.utc_now(:second) |> DateTime.add(600, :second)

    assert build_conn()
           |> put_req_header(
             "x-agentic-assistant-platform-timestamp",
             DateTime.to_iso8601(future)
           )
           |> IntegrationTimestamp.call(tolerance_seconds: 300)
           |> response(401) =~ "stale_timestamp"
  end
end
