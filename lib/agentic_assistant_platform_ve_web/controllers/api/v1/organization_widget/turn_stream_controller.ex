defmodule AgenticAssistantPlatformVeWeb.Api.V1.OrganizationWidget.TurnStreamController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

  plug WidgetRateLimit, [mode: :message_stream] when action in [:create, :retry, :cancel]

  def create(conn, %{"session_id" => session_id} = params) do
    content = params["message"] || params["content"]
    metadata = params["metadata"] || %{}
    scope = conn.assigns.assistant_runtime_scope

    with {:ok, %{turn: %Turn{} = turn}} <-
           Chat.start_runtime_turn(scope, session_id, content,
             client_turn_id: params["client_turn_id"],
             metadata: metadata
           ),
         {:ok, %Turn{} = turn} <- Chat.run_runtime_turn(scope, turn) do
      stream_turn(conn, turn)
    else
      error -> handle_turn_error(conn, error)
    end
  end

  def retry(conn, %{"session_id" => session_id, "turn_id" => turn_id}) do
    scope = conn.assigns.assistant_runtime_scope

    with {:ok, %Turn{} = turn} <- Chat.retry_runtime_turn(scope, session_id, turn_id),
         {:ok, %Turn{} = turn} <- Chat.run_runtime_turn(scope, turn) do
      stream_turn(conn, turn)
    else
      error -> handle_turn_error(conn, error)
    end
  end

  def cancel(conn, %{"session_id" => session_id, "turn_id" => turn_id}) do
    with {:ok, %Turn{} = turn} <-
           Chat.cancel_runtime_turn(conn.assigns.assistant_runtime_scope, session_id, turn_id) do
      conn
      |> put_status(:accepted)
      |> json(%{
        status: cancellation_status(turn),
        turn: turn_json(turn)
      })
    else
      error -> handle_turn_error(conn, error)
    end
  end

  defp stream_turn(conn, %Turn{} = turn) do
    conn
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_header("connection", "keep-alive")
    |> put_resp_content_type("text/event-stream")
    |> send_chunked(200)
    |> stream_events(Chat.stream_widget_turn(turn), turn)
  end

  defp stream_events(conn, stream, turn) do
    Enum.reduce_while(stream, conn, fn event, conn ->
      case chunk(conn, sse(event, turn)) do
        {:ok, conn} -> {:cont, conn}
        {:error, _reason} -> {:halt, conn}
      end
    end)
  end

  defp sse(%StreamEvent{type: :started}, turn) do
    encode_sse("message_started", %{
      "status" => "started",
      "turn" => turn_json(%{turn | status: "running", public_status: "thinking"})
    })
  end

  defp sse(%StreamEvent{type: :tool_call_delta, metadata: metadata}, turn) do
    encode_sse("tool_call", %{
      "status" => "running",
      "turn" => turn_json(%{turn | status: "running", public_status: "tool_running"}),
      "tool_activity_text" => ToolActivity.public_text(metadata["tool_activity_text"])
    })
  end

  defp sse(%StreamEvent{type: :workflow_progress, metadata: metadata}, turn) do
    progress = public_workflow_progress(metadata)
    public_status = public_status_for_progress(progress)

    turn =
      %{
        turn
        | status: "running",
          public_status: public_status,
          metadata: ToolActivity.put_progress_metadata(turn.metadata || %{}, progress["phase_id"])
      }

    encode_sse("workflow_progress", %{
      "status" => "running",
      "turn" => turn_json(turn),
      "progress" => progress
    })
  end

  defp sse(%StreamEvent{type: :cancelling}, turn) do
    turn =
      %{
        turn
        | status: "running",
          metadata: Map.put(turn.metadata || %{}, "cancellation_requested", true)
      }

    encode_sse("cancelling", %{
      "status" => "cancelling",
      "turn" => turn_json(turn),
      "message" => "Deteniendo la respuesta al finalizar el paso actual."
    })
  end

  defp sse(%StreamEvent{type: :completed, metadata: metadata}, turn) do
    assistant_message = metadata["assistant_message"]

    encode_sse("completed", %{
      "turn" => turn_json(%{turn | status: "completed", public_status: "completed"}),
      "assistant_response" => message_json(assistant_message),
      "grounding" => metadata["grounding"] || %{}
    })
  end

  defp sse(%StreamEvent{type: :cancelled}, turn) do
    encode_sse("cancelled", %{
      "status" => "cancelled",
      "turn" => turn_json(%{turn | status: "cancelled", public_status: "cancelled"}),
      "message" => "Respuesta detenida."
    })
  end

  defp sse(%StreamEvent{type: :failed, error: %LLMError{} = error}, turn) do
    public_error =
      %{
        "code" => public_error_code(error),
        "message" => public_error_message(error)
      }
      |> Map.merge(ErrorHelpers.public_error_metadata(error))

    encode_sse("error", %{
      "turn" => turn_json(%{turn | status: "failed", public_status: "failed"}),
      "error" => public_error
    })
  end

  defp sse(%StreamEvent{type: :delta}, turn) do
    encode_sse("message_started", %{"status" => "started", "turn" => turn_json(turn)})
  end

  defp encode_sse(event, payload) do
    "event: #{event}\ndata: #{Jason.encode!(payload)}\n\n"
  end

  defp handle_turn_error(conn, {:error, :not_found}) do
    ErrorHelpers.send_error(conn, 404, "not_found", "Turn not found")
  end

  defp handle_turn_error(conn, {:error, :client_turn_id_required}) do
    ErrorHelpers.send_error(conn, 422, "client_turn_id_required", "Client turn id is required")
  end

  defp handle_turn_error(conn, {:error, :invalid_client_turn_id}) do
    ErrorHelpers.send_error(conn, 422, "invalid_client_turn_id", "Client turn id is invalid")
  end

  defp handle_turn_error(conn, {:error, :turn_not_retryable}) do
    ErrorHelpers.send_error(conn, 409, "turn_not_retryable", "Turn is not retryable")
  end

  defp handle_turn_error(conn, {:error, :message_required}) do
    ErrorHelpers.send_error(conn, 422, "message_required", "Message is required")
  end

  defp handle_turn_error(conn, {:error, :message_too_long}) do
    ErrorHelpers.send_error(conn, 422, "message_too_long", "Message is too long")
  end

  defp handle_turn_error(conn, {:error, :session_closed}) do
    ErrorHelpers.send_error(conn, 409, "session_closed", "Session is closed")
  end

  defp handle_turn_error(conn, {:error, :session_expired}) do
    ErrorHelpers.send_error(conn, 410, "session_expired", "Session is expired")
  end

  defp handle_turn_error(conn, {:error, _reason}) do
    ErrorHelpers.send_error(conn, 503, "assistant_unavailable", "Assistant is unavailable")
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
    |> maybe_put_workflow_progress(turn)
    |> maybe_put_cancellation_requested(turn)
    |> maybe_put_tool_activity_text(turn)
  end

  defp maybe_put_workflow_progress(payload, %Turn{status: status} = turn)
       when status in ["queued", "running"] do
    case ToolActivity.public_progress(turn.metadata || %{}) do
      %{} = progress -> Map.put(payload, :workflow_progress, progress)
      _other -> payload
    end
  end

  defp maybe_put_workflow_progress(payload, _turn), do: payload

  defp maybe_put_cancellation_requested(payload, %Turn{status: status, metadata: metadata})
       when status in ["queued", "running"] do
    if AgenticAssistantPlatformVe.Chat.TurnLifecycle.cancellation_requested_metadata?(
         metadata || %{}
       ) do
      Map.put(payload, :cancellation_requested, true)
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
    Map.put(
      payload,
      :tool_activity_text,
      ToolActivity.public_text((turn.metadata || %{})["tool_activity_text"])
    )
  end

  defp maybe_put_tool_activity_text(payload, _turn), do: payload

  defp public_status_for_progress(%{"phase_id" => "checking_catalog"}), do: "tool_running"
  defp public_status_for_progress(_progress), do: "thinking"

  defp public_workflow_progress(metadata) do
    ToolActivity.public_progress(metadata) ||
      Map.fetch!(
        ToolActivity.progress_metadata("understanding"),
        ToolActivity.workflow_progress_key()
      )
  end

  defp cancellation_status(%Turn{status: "cancelled"}), do: "cancelled"

  defp cancellation_status(%Turn{status: status}) when status in ["completed", "failed"],
    do: "terminal"

  defp cancellation_status(_turn), do: "cancelling"

  defp message_json(%Message{} = message) do
    %{
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      metadata: public_message_metadata(message),
      inserted_at: message.inserted_at
    }
  end

  defp message_json(_message), do: nil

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

  defp public_error_code(%LLMError{type: :invalid_request}), do: "invalid_message"
  defp public_error_code(%LLMError{}), do: "assistant_unavailable"

  defp public_error_message(%LLMError{type: :invalid_request}),
    do: "Message could not be processed"

  defp public_error_message(%LLMError{}), do: "Assistant is unavailable"
end
