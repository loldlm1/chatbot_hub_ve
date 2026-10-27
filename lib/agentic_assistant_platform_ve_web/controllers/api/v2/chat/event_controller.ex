defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.EventController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.{ApiKeys, Chat}
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.{ErrorHelpers, Projection}
  alias AgenticAssistantPlatformVeWeb.Plugs.ChatAuth
  alias AgenticAssistantPlatformVeWeb.ChatStream

  def index(conn, %{"id" => id, "turn_id" => turn_id} = params) do
    with true <- Map.keys(params) -- ["id", "turn_id", "cursor", "attempt"] == [],
         :ok <- Projection.rate(conn, :events, 30),
         {:ok, session} <- Projection.authorize(conn, id),
         %Turn{chat_session_id: session_id} = turn when session_id == session.id <-
           Chat.get_turn(conn.assigns.tenant_scope, turn_id),
         {:ok, cursor, attempt} <- ChatStream.cursor(conn, params) do
      ChatStream.serve(
        conn,
        conn.assigns.tenant_scope,
        id,
        turn,
        cursor,
        attempt,
        fn -> still_authorized(conn, id) end,
        &ErrorHelpers.send_error/2
      )
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      nil -> ErrorHelpers.send_error(conn, :not_found)
      %Turn{} -> ErrorHelpers.send_error(conn, :not_found)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end

  defp still_authorized(conn, id) do
    with {:ok, token} <- ChatAuth.token(conn),
         {:ok, %{scope: scope}} <- ApiKeys.verify_token(token, "widget", ["widget:chat"]),
         true <- scope.tenant_id == conn.assigns.tenant_scope.tenant_id,
         {:ok, _} <- Projection.authorize(conn, id),
         do: :ok,
         else: (_ -> {:error, :forbidden})
  end
end
