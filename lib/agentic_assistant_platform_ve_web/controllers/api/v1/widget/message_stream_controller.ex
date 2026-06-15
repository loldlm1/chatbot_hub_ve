defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.MessageStreamController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

  plug WidgetRateLimit, [mode: :message_stream] when action in [:create]

  def create(conn, %{"session_id" => session_id} = params) do
    content = params["message"] || params["content"]
    metadata = params["metadata"] || %{}

    with {:ok, chat_response_attrs} <- Widget.chat_response_attrs(conn.assigns.tenant_scope),
         {:ok, %{stream: stream}} <-
           Chat.respond_to_user_message_stream(
             conn.assigns.tenant_scope,
             session_id,
             content,
             Keyword.merge([metadata: metadata], chat_response_attrs)
           ) do
      conn
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("connection", "keep-alive")
      |> put_resp_content_type("text/event-stream")
      |> send_chunked(200)
      |> stream_events(stream)
    else
      error ->
        handle_message_error(conn, error)
    end
  end

  defp stream_events(conn, stream) do
    Enum.reduce_while(stream, conn, fn event, conn ->
      case chunk(conn, sse(event)) do
        {:ok, conn} -> {:cont, conn}
        {:error, _reason} -> {:halt, conn}
      end
    end)
  end

  defp sse(%StreamEvent{type: :started}) do
    encode_sse("message_started", %{"status" => "started"})
  end

  defp sse(%StreamEvent{type: :delta, content: content}) do
    encode_sse("delta", %{"delta" => content || ""})
  end

  defp sse(%StreamEvent{type: :tool_call_delta, metadata: metadata}) do
    encode_sse("tool_call", %{
      "status" => "running",
      "tool_calls" => safe_tool_progress(metadata["tool_calls"]),
      "tool_activity_text" => ToolActivity.public_text(metadata["tool_activity_text"])
    })
  end

  defp sse(%StreamEvent{type: :workflow_progress, metadata: metadata}) do
    encode_sse("workflow_progress", %{
      "status" => "running",
      "progress" => public_workflow_progress(metadata)
    })
  end

  defp sse(%StreamEvent{type: :completed, metadata: metadata}) do
    assistant_message = metadata["assistant_message"]

    encode_sse("completed", %{
      "assistant_response" => message_json(assistant_message),
      "grounding" => metadata["grounding"] || %{}
    })
  end

  defp sse(%StreamEvent{type: :failed, error: %LLMError{} = error}) do
    public_error =
      %{
        "code" => public_error_code(error),
        "message" => public_error_message(error)
      }
      |> Map.merge(ErrorHelpers.public_error_metadata(error))

    encode_sse("error", %{
      "error" => public_error
    })
  end

  defp encode_sse(event, payload) do
    "event: #{event}\ndata: #{Jason.encode!(payload)}\n\n"
  end

  defp handle_message_error(conn, {:error, %Ecto.Changeset{}}) do
    ErrorHelpers.send_error(conn, 503, "assistant_unavailable", "Assistant is unavailable")
  end

  defp handle_message_error(conn, {:error, :not_found}) do
    ErrorHelpers.send_error(conn, 404, "not_found", "Session not found")
  end

  defp handle_message_error(conn, {:error, :message_required}) do
    ErrorHelpers.send_error(conn, 422, "message_required", "Message is required")
  end

  defp handle_message_error(conn, {:error, :message_too_long}) do
    ErrorHelpers.send_error(conn, 422, "message_too_long", "Message is too long")
  end

  defp handle_message_error(conn, {:error, :session_closed}) do
    ErrorHelpers.send_error(conn, 409, "session_closed", "Session is closed")
  end

  defp handle_message_error(conn, {:error, :session_expired}) do
    ErrorHelpers.send_error(conn, 410, "session_expired", "Session is expired")
  end

  defp handle_message_error(conn, {:error, %{reason: %LLMError{} = error}}) do
    ErrorHelpers.send_error(
      conn,
      public_status(error),
      public_error_code(error),
      public_error_message(error),
      error
    )
  end

  defp handle_message_error(conn, {:error, _error}) do
    ErrorHelpers.send_error(conn, 422, "invalid_message", "Message could not be stored")
  end

  defp public_status(%LLMError{type: type}) when type in [:invalid_request, :content_too_large],
    do: 422

  defp public_status(%LLMError{type: type}) when type in [:rate_limited, :capacity_limited],
    do: 429

  defp public_status(%LLMError{type: :budget_exceeded}), do: 429
  defp public_status(%LLMError{}), do: 503

  defp public_error_code(%LLMError{type: :budget_exceeded}), do: "assistant_budget_exceeded"
  defp public_error_code(%LLMError{type: :rate_limited}), do: "assistant_rate_limited"
  defp public_error_code(%LLMError{type: :capacity_limited}), do: "assistant_capacity_limited"
  defp public_error_code(%LLMError{type: :invalid_request}), do: "invalid_message"
  defp public_error_code(%LLMError{}), do: "assistant_unavailable"

  defp public_error_message(%LLMError{type: :invalid_request}),
    do: "Message could not be processed"

  defp public_error_message(%LLMError{type: :budget_exceeded}), do: "Assistant budget exceeded"
  defp public_error_message(%LLMError{}), do: "Assistant is unavailable"

  defp message_json(%Message{} = message) do
    %{
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      redaction_metadata: message.redaction_metadata,
      metadata: message.metadata,
      retention_until: message.retention_until,
      inserted_at: message.inserted_at
    }
  end

  defp message_json(_message), do: nil

  defp safe_tool_progress(tool_calls) when is_list(tool_calls) do
    Enum.map(tool_calls, fn
      %{"function" => %{"name" => name}} when is_binary(name) -> %{"name" => name}
      _other -> %{"name" => "tool"}
    end)
  end

  defp safe_tool_progress(_tool_calls), do: []

  defp public_workflow_progress(metadata) do
    ToolActivity.public_progress(metadata) ||
      Map.fetch!(
        ToolActivity.progress_metadata("understanding"),
        ToolActivity.workflow_progress_key()
      )
  end
end
