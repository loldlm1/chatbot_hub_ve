defmodule AgenticAssistantPlatformVeWeb.Owner.PreviewEventController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVeWeb.{ChatStream, OwnerPreview}

  def index(conn, %{"conversation_id" => id, "turn_id" => turn_id} = params) do
    with :ok <- OwnerPreview.fields(conn, ~w(cursor attempt)),
         :ok <- OwnerPreview.rate(conn, :events, 30),
         {:ok, ctx} <- OwnerPreview.authorize(conn, id),
         %Turn{chat_session_id: session_id} = turn when session_id == ctx.session.id <-
           Chat.get_turn(ctx.scope, turn_id),
         {:ok, cursor, attempt} <- ChatStream.cursor(conn, params) do
      ChatStream.serve(
        conn,
        ctx.scope,
        id,
        turn,
        cursor,
        attempt,
        fn ->
          case OwnerPreview.authorize(conn, id) do
            {:ok, _} -> :ok
            {:error, reason} -> {:error, reason}
          end
        end,
        &OwnerPreview.error/2
      )
    else
      {:error, reason} -> OwnerPreview.error(conn, reason)
      _ -> OwnerPreview.error(conn, :not_found)
    end
  end
end
