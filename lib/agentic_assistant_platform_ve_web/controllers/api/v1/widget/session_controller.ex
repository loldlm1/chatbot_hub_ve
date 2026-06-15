defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.SessionController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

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
      "id" => turn.public_id,
      "status" => turn.status,
      "public_status" => turn.public_status,
      "retry_count" => turn.retry_count,
      "user_sequence" => turn.user_message && turn.user_message.sequence,
      "assistant_sequence" => turn.assistant_message && turn.assistant_message.sequence,
      "inserted_at" => turn.inserted_at,
      "completed_at" => turn.completed_at
    }
    |> maybe_put_workflow_progress(turn)
    |> maybe_put_cancellation_requested(turn)
    |> maybe_put_tool_activity_text(turn)
    |> maybe_put("error", public_turn_error(turn))
  end

  defp maybe_put_workflow_progress(payload, %Turn{status: status} = turn)
       when status in ["queued", "running"] do
    case ToolActivity.public_progress(turn.metadata || %{}) do
      %{} = progress -> Map.put(payload, "workflow_progress", progress)
      _other -> payload
    end
  end

  defp maybe_put_workflow_progress(payload, _turn), do: payload

  defp maybe_put_cancellation_requested(payload, %Turn{status: status, metadata: metadata})
       when status in ["queued", "running"] do
    if AgenticAssistantPlatformVe.Chat.TurnLifecycle.cancellation_requested_metadata?(
         metadata || %{}
       ) do
      Map.put(payload, "cancellation_requested", true)
    else
      payload
    end
  end

  defp maybe_put_cancellation_requested(payload, _turn), do: payload

  defp maybe_put_tool_activity_text(
         payload,
         %Turn{status: status, public_status: "tool_running"} = turn
       )
       when status in ["queued", "running"] do
    maybe_put(
      payload,
      "tool_activity_text",
      ToolActivity.public_text((turn.metadata || %{})["tool_activity_text"])
    )
  end

  defp maybe_put_tool_activity_text(payload, _turn), do: payload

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
          "store_name",
          "source_label",
          "source_store_id",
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

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, []), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp grounding_value(map), do: Map.get(map, "grounding") || Map.get(map, :grounding)

  defp public_turn_error(%Turn{status: "failed"} = turn) do
    %{
      "code" => public_turn_error_code(turn.error_type),
      "message" => public_turn_error_message(turn.error_type)
    }
    |> maybe_put("retry_after_ms", retry_after_ms(turn.metadata || %{}))
  end

  defp public_turn_error(_turn), do: nil

  defp public_turn_error_code("budget_exceeded"), do: "assistant_budget_exceeded"
  defp public_turn_error_code("rate_limited"), do: "assistant_rate_limited"
  defp public_turn_error_code("capacity_limited"), do: "assistant_capacity_limited"
  defp public_turn_error_code("invalid_request"), do: "invalid_message"
  defp public_turn_error_code(_error_type), do: "assistant_unavailable"

  defp public_turn_error_message("budget_exceeded"), do: "Assistant budget exceeded"
  defp public_turn_error_message("invalid_request"), do: "Message could not be processed"
  defp public_turn_error_message(_error_type), do: "Assistant is unavailable"

  defp retry_after_ms(metadata) when is_map(metadata) do
    retry = metadata["provider_retry"] || metadata[:provider_retry] || %{}

    [
      retry["cooldown_ms"],
      retry[:cooldown_ms],
      retry["retry_after_ms"],
      retry[:retry_after_ms]
    ]
    |> Enum.find_value(&normalize_retry_after_ms/1)
  end

  defp retry_after_ms(_metadata), do: nil

  defp normalize_retry_after_ms(value) when is_integer(value) and value > 0, do: value

  defp normalize_retry_after_ms(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> nil
    end
  end

  defp normalize_retry_after_ms(_value), do: nil

  defp public_metadata(metadata) when is_map(metadata) do
    Map.take(metadata, ["locale", "external_visitor_id"])
  end

  defp public_metadata(_metadata), do: %{}
end
