defmodule AgenticAssistantPlatformVeWeb.Plugs.DebugSession do
  @moduledoc """
  Propagates the cross-stack debug session id into request-local diagnostics.

  The value is operational correlation only. It must not authorize requests,
  select tenants, or change runtime behavior.
  """

  import Plug.Conn

  require Logger

  @header "x-debug-session-id"
  @private_key :debug_session_id
  @format ~r/\Adbg_[A-Za-z0-9_-]{8,96}\z/

  def init(opts), do: opts

  def call(conn, _opts) do
    case conn |> get_req_header(@header) |> List.first() |> normalize() do
      nil ->
        conn

      debug_session_id ->
        Logger.metadata(debug_session_id: debug_session_id)
        set_sentry_tag(debug_session_id)
        put_private(conn, @private_key, debug_session_id)
    end
  end

  def normalize(value) when is_binary(value) do
    value = String.trim(value)

    if Regex.match?(@format, value), do: value
  end

  def normalize(_value), do: nil

  defp set_sentry_tag(debug_session_id) do
    Sentry.Context.set_tags_context(%{debug_session_id: debug_session_id})
  rescue
    _error -> :ok
  end
end
