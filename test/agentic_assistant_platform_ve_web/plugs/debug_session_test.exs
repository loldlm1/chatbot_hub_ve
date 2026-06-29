defmodule AgenticAssistantPlatformVeWeb.Plugs.DebugSessionTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias AgenticAssistantPlatformVeWeb.Plugs.DebugSession

  @valid_id "dbg_20260629_widget_catalog-answer"

  setup do
    Logger.metadata([])
    Sentry.Context.clear_all()

    on_exit(fn ->
      Logger.metadata([])
      Sentry.Context.clear_all()
    end)
  end

  test "normalizes only bounded debug session ids" do
    assert DebugSession.normalize(" #{@valid_id} ") == @valid_id

    refute DebugSession.normalize(nil)
    refute DebugSession.normalize("")
    refute DebugSession.normalize("20260629_widget")
    refute DebugSession.normalize("dbg_short")
    refute DebugSession.normalize("dbg_20260629_widget.catalog")
    refute DebugSession.normalize("dbg_#{String.duplicate("a", 97)}")
    refute DebugSession.normalize("dbg_20260629_catalog_á")
  end

  test "stores valid debug session id in conn private, logger metadata, and Sentry tags" do
    conn =
      conn(:get, "/up")
      |> put_req_header("x-debug-session-id", @valid_id)
      |> DebugSession.call([])

    assert conn.private.debug_session_id == @valid_id
    assert Logger.metadata()[:debug_session_id] == @valid_id
    assert Sentry.Context.get_all().tags.debug_session_id == @valid_id
  end

  test "ignores invalid debug session ids" do
    conn =
      conn(:get, "/up")
      |> put_req_header("x-debug-session-id", "not-a-debug-id")
      |> DebugSession.call([])

    refute Map.has_key?(conn.private, :debug_session_id)
    refute Logger.metadata()[:debug_session_id]
    refute Map.has_key?(Sentry.Context.get_all().tags, :debug_session_id)
  end
end
