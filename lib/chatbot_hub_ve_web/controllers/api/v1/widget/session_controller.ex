defmodule ChatbotHubVeWeb.Api.V1.Widget.SessionController do
  use ChatbotHubVeWeb, :controller

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVeWeb.Api.V1.Widget.ErrorHelpers
  alias ChatbotHubVeWeb.Plugs.WidgetRateLimit

  @recent_message_limit 12

  plug WidgetRateLimit, [mode: :session_create] when action in [:create, :show]

  def create(conn, params) do
    scope = conn.assigns.tenant_scope

    case params["session_id"] do
      value when is_binary(value) and value != "" ->
        with {:ok, %Session{} = session} <- Chat.resume_session(scope, value) do
          conn
          |> put_status(:ok)
          |> json(session_payload(scope, session))
        else
          error -> handle_session_error(conn, error)
        end

      _other ->
        attrs = %{
          origin: conn.assigns.widget_origin,
          anonymous_ref: params["anonymous_ref"],
          metadata: params["metadata"] || %{}
        }

        with {:ok, %Session{} = session} <- Chat.start_session(scope, attrs) do
          conn
          |> put_status(:created)
          |> json(session_payload(scope, session))
        else
          error -> handle_session_error(conn, error)
        end
    end
  end

  def show(conn, %{"session_id" => session_id}) do
    with {:ok, %Session{} = session} <- Chat.resume_session(conn.assigns.tenant_scope, session_id) do
      json(conn, session_payload(conn.assigns.tenant_scope, session))
    else
      error -> handle_session_error(conn, error)
    end
  end

  defp handle_session_error(conn, {:error, :not_found}) do
    ErrorHelpers.send_error(conn, 404, "not_found", "Session not found")
  end

  defp handle_session_error(conn, {:error, :session_closed}) do
    ErrorHelpers.send_error(conn, 409, "session_closed", "Session is closed")
  end

  defp handle_session_error(conn, {:error, :session_expired}) do
    ErrorHelpers.send_error(conn, 410, "session_expired", "Session is expired")
  end

  defp handle_session_error(conn, {:error, _changeset}) do
    ErrorHelpers.send_error(conn, 422, "invalid_session", "Session could not be created")
  end

  defp session_json(%Session{} = session) do
    %{
      id: session.public_id,
      status: session.status,
      origin: session.origin,
      anonymous_ref: session.anonymous_ref,
      metadata: public_metadata(session.metadata),
      last_seen_at: session.last_seen_at,
      expires_at: session.expires_at
    }
  end

  defp session_payload(scope, %Session{} = session) do
    %{
      session: session_json(session),
      messages: messages_json(scope, session)
    }
  end

  defp messages_json(scope, %Session{} = session) do
    case Chat.list_recent_messages(scope, session, limit: @recent_message_limit) do
      messages when is_list(messages) -> Enum.map(messages, &message_json/1)
      {:error, _reason} -> []
    end
  end

  defp message_json(%Message{} = message) do
    %{
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      metadata: message.metadata,
      inserted_at: message.inserted_at
    }
  end

  defp public_metadata(metadata) when is_map(metadata) do
    Map.take(metadata, ["locale", "external_visitor_id"])
  end

  defp public_metadata(_metadata), do: %{}
end
