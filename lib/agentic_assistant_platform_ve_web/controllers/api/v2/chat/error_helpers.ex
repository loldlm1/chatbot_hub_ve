defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.ErrorHelpers do
  @moduledoc false
  import Plug.Conn
  @unauthorized [:unauthorized, :invalid_session]
  @forbidden [:insufficient_scope, :forbidden, :tenant_inactive, :origin_not_allowed]
  @gone [:session_expired, :session_closed, :expired_event_history]
  @conflict [
    :attempt_changed,
    :not_retryable,
    :stale_retry,
    :attempt_limit,
    :stale_attempt,
    :stale_conversation,
    :terminal_turn
  ]
  @bad [
    :invalid_request,
    :invalid_cursor,
    :invalid_idempotency_key,
    :invalid_message,
    :message_too_long,
    :message_required
  ]
  @unavailable [
    :provider_unavailable,
    :enqueue_failed,
    :accounting_unavailable,
    :event_unavailable
  ]
  def send_error(conn, reason) do
    {status, code} =
      cond do
        reason in @unauthorized -> {401, reason}
        reason in @forbidden -> {403, reason}
        reason in @gone -> {410, reason}
        reason in @conflict -> {409, reason}
        reason in @bad -> {400, reason}
        reason in [:rate_limited, :capacity_limited] -> {429, :rate_limited}
        reason == :not_found -> {404, :not_found}
        reason in @unavailable -> {503, :provider_unavailable}
        true -> {503, :unavailable}
      end

    conn = if status == 429, do: put_resp_header(conn, "retry-after", "60"), else: conn

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: %{code: code}}))
    |> halt()
  end
end
