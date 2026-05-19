defmodule ChatbotHubVeWeb.Api.V1.Widget.SessionController do
  use ChatbotHubVeWeb, :controller

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVeWeb.Api.V1.Widget.ErrorHelpers
  alias ChatbotHubVeWeb.Plugs.WidgetRateLimit

  @recent_message_limit 12
  @recent_turn_limit 12

  plug WidgetRateLimit, [mode: :session_create] when action in [:create]
  plug WidgetRateLimit, [mode: :session_snapshot] when action in [:show]

  def create(conn, params) do
    scope = conn.assigns.tenant_scope

    case params["session_id"] do
      value when is_binary(value) and value != "" ->
        with {:ok, %Session{} = session} <-
               Chat.resume_widget_session(scope, value, conn.assigns.widget_origin) do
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
    with {:ok, %Session{} = session} <-
           Chat.resume_widget_session(
             conn.assigns.tenant_scope,
             session_id,
             conn.assigns.widget_origin
           ) do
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
      messages: messages_json(scope, session),
      turns: turns_json(scope, session)
    }
  end

  defp messages_json(scope, %Session{} = session) do
    case Chat.list_recent_messages(scope, session, limit: @recent_message_limit) do
      messages when is_list(messages) -> Enum.map(messages, &message_json/1)
      {:error, _reason} -> []
    end
  end

  defp turns_json(scope, %Session{} = session) do
    case Chat.list_recent_turns(scope, session, limit: @recent_turn_limit) do
      turns when is_list(turns) ->
        turns
        |> Enum.reverse()
        |> Enum.map(&turn_json/1)

      {:error, _reason} ->
        []
    end
  end

  defp message_json(%Message{} = message) do
    %{
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      metadata: public_message_metadata(message),
      inserted_at: message.inserted_at
    }
  end

  defp turn_json(%Turn{} = turn) do
    %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      user_sequence: turn.user_message && turn.user_message.sequence,
      assistant_sequence: turn.assistant_message && turn.assistant_message.sequence,
      inserted_at: turn.inserted_at,
      completed_at: turn.completed_at
    }
  end

  defp public_message_metadata(%Message{role: "assistant", metadata: metadata})
       when is_map(metadata) do
    case public_grounding_metadata(metadata) do
      grounding when map_size(grounding) > 0 -> %{grounding: grounding}
      _empty -> %{}
    end
  end

  defp public_message_metadata(_message), do: %{}

  defp public_grounding_metadata(metadata) do
    metadata
    |> grounding_value()
    |> case do
      grounding when is_map(grounding) ->
        grounding
        |> Map.take(["citations", "presentation"])
        |> normalize_public_grounding()

      _other ->
        %{}
    end
  end

  defp normalize_public_grounding(grounding) when is_map(grounding) do
    safe_citations =
      grounding
      |> Map.get("citations", [])
      |> List.wrap()
      |> Enum.filter(&is_map/1)
      |> Enum.map(
        &Map.take(&1, [
          "title",
          "url",
          "image_url",
          "price",
          "currency",
          "reference_price",
          "reference_currency",
          "exchange_rate",
          "exchange_rate_updated_at",
          "price_updated_at",
          "available",
          "in_stock",
          "purchasable"
        ])
      )
      |> Enum.reject(&(map_size(&1) == 0))
      |> Enum.take(5)

    presentation =
      case get_in(grounding, ["presentation", "mode"]) do
        mode when mode in ["none", "related", "recommended"] -> %{"mode" => mode}
        _other -> nil
      end

    %{}
    |> maybe_put("citations", safe_citations)
    |> maybe_put("presentation", presentation)
  end

  defp normalize_public_grounding(_metadata), do: %{}

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, []), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp grounding_value(map), do: Map.get(map, "grounding") || Map.get(map, :grounding)

  defp public_metadata(metadata) when is_map(metadata) do
    Map.take(metadata, ["locale", "external_visitor_id"])
  end

  defp public_metadata(_metadata), do: %{}
end
