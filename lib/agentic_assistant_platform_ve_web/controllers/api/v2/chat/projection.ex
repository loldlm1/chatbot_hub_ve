defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.Projection do
  @moduledoc false
  import Plug.Conn
  alias AgenticAssistantPlatformVe.{Chat, RateLimit}

  def authorize(conn, id) do
    capability =
      case get_req_header(conn, "x-conversation-capability") do
        [value] -> value
        _ -> nil
      end

    Chat.authorize_conversation(
      conn.assigns.tenant_scope,
      id,
      conn.assigns.chat_origin,
      capability
    )
  end

  def session(s),
    do: %{
      id: s.public_id,
      status: s.status,
      expires_at: s.expires_at,
      version: s.conversation_version
    }

  def message(m), do: %{role: m.role, sequence: m.sequence, text: m.content_redacted}

  def turn(t),
    do: %{
      id: t.public_id,
      status: t.status,
      attempt: t.retry_count + 1,
      generation: t.attempt_generation,
      error: t.error_type,
      events: "/api/v2/chat/conversations/#{t.session.public_id}/turns/#{t.public_id}/events"
    }

  def turn(t, session), do: turn(%{t | session: session})

  def rate(conn, action, limit) do
    case RateLimit.hit({:chat_action, conn.assigns.chat_key_id, action}, 60_000, limit) do
      {:allow, _} -> :ok
      _ -> {:error, :rate_limited}
    end
  end
end
