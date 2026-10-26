defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.ConversationController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.{ErrorHelpers, Projection}

  def create(conn, params) do
    with true <- params == %{},
         :ok <- Projection.rate(conn, :create, 10),
         {:ok, %{session: session, capability: capability}} <-
           Chat.create_conversation(conn.assigns.tenant_scope, conn.assigns.chat_origin) do
      conn
      |> put_status(201)
      |> json(%{conversation: Projection.session(session), capability: capability})
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    with :ok <- Projection.rate(conn, :read, 60),
         {:ok, session} <- Projection.authorize(conn, id),
         messages when is_list(messages) <-
           Chat.list_recent_messages(conn.assigns.tenant_scope, session) do
      json(conn, %{
        conversation: Projection.session(session),
        messages: Enum.map(messages, &Projection.message/1)
      })
    else
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end
end
