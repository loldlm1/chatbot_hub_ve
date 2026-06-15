defmodule AgenticAssistantPlatformVeWeb.Api.V1.Widget.MessageController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit

  plug WidgetRateLimit, [mode: :message_create] when action in [:create]

  def create(conn, %{"session_id" => session_id} = params) do
    content = params["message"] || params["content"]
    metadata = params["metadata"] || %{}

    with {:ok, chat_response_attrs} <-
           Widget.chat_response_attrs(conn.assigns.tenant_scope),
         {:ok,
          %{user_message: %Message{} = message, assistant_message: %Message{} = assistant_message}} <-
           Chat.respond_to_user_message(
             conn.assigns.tenant_scope,
             session_id,
             content,
             Keyword.merge([metadata: metadata], chat_response_attrs)
           ) do
      conn
      |> put_status(:created)
      |> json(%{
        message: message_json(message),
        assistant_response: message_json(assistant_message)
      })
    else
      error -> handle_message_error(conn, error)
    end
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

  defp handle_message_error(
         conn,
         {:error, %{reason: %LLMError{type: :budget_exceeded} = error}}
       ) do
    ErrorHelpers.send_error(
      conn,
      429,
      "assistant_budget_exceeded",
      "Assistant budget exceeded",
      error
    )
  end

  defp handle_message_error(
         conn,
         {:error, %{reason: %LLMError{type: :rate_limited} = error}}
       ) do
    ErrorHelpers.send_error(
      conn,
      429,
      "assistant_rate_limited",
      "Assistant is temporarily rate limited",
      error
    )
  end

  defp handle_message_error(conn, {:error, %{reason: %LLMError{type: type}}})
       when type in [
              :timeout,
              :temporary_unavailable,
              :provider_unavailable,
              :configuration_error
            ] do
    ErrorHelpers.send_error(conn, 503, "assistant_unavailable", "Assistant is unavailable")
  end

  defp handle_message_error(
         conn,
         {:error, %{reason: %LLMError{type: :capacity_limited} = error}}
       ) do
    ErrorHelpers.send_error(
      conn,
      429,
      "assistant_capacity_limited",
      "Assistant capacity limited",
      error
    )
  end

  defp handle_message_error(
         conn,
         {:error, %{reason: %LLMError{type: :invalid_request}}}
       ) do
    ErrorHelpers.send_error(conn, 422, "invalid_message", "Message could not be processed")
  end

  defp handle_message_error(conn, {:error, _error}) do
    ErrorHelpers.send_error(conn, 422, "invalid_message", "Message could not be stored")
  end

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
end
