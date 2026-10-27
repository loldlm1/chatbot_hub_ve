defmodule AgenticAssistantPlatformVeWeb.Owner.PreviewController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVeWeb.OwnerPreview
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.Projection

  def create(conn, _) do
    with :ok <- OwnerPreview.fields(conn, []),
         :ok <- OwnerPreview.write_origin(conn),
         :ok <- OwnerPreview.rate(conn, :create, 10),
         {:ok, ctx} <- OwnerPreview.authority(conn),
         {:ok, %{session: session, capability: capability}} <-
           Chat.create_conversation(ctx.scope, ctx.origin) do
      conn
      |> put_session(:owner_preview, %{
        "tenant_public_id" => ctx.scope.tenant_public_id,
        "conversation_public_id" => session.public_id,
        "capability" => capability
      })
      |> put_status(201)
      |> json(%{conversation: Projection.session(session)})
    else
      {:error, reason} -> OwnerPreview.error(conn, reason)
    end
  end

  def show(conn, %{"conversation_id" => id}) do
    with :ok <- OwnerPreview.fields(conn, []),
         :ok <- OwnerPreview.rate(conn, :read, 60),
         {:ok, ctx} <- OwnerPreview.authorize(conn, id),
         messages when is_list(messages) <- Chat.list_recent_messages(ctx.scope, ctx.session) do
      json(conn, %{
        conversation: Projection.session(ctx.session),
        messages: Enum.map(messages, &Projection.message/1)
      })
    else
      {:error, reason} -> OwnerPreview.error(conn, reason)
    end
  end

  def send_turn(conn, %{"conversation_id" => id}) do
    with :ok <- OwnerPreview.fields(conn, ~w(input client_turn_id)),
         :ok <- OwnerPreview.write_origin(conn),
         :ok <- OwnerPreview.rate(conn, :turn, 30),
         {:ok, ctx} <- OwnerPreview.authorize(conn, id),
         {:ok, turn, _} <-
           Chat.submit_owner_turn(
             ctx.owner,
             ctx.scope,
             id,
             ctx.origin,
             conn.body_params["client_turn_id"],
             conn.body_params["input"]
           ) do
      conn |> put_status(202) |> json(%{turn: OwnerPreview.turn(turn, ctx.session, conn)})
    else
      {:error, reason} -> OwnerPreview.error(conn, reason)
    end
  end

  def cancel(conn, params), do: change_turn(conn, params, :cancel)
  def retry(conn, params), do: change_turn(conn, params, :retry)

  defp change_turn(conn, %{"conversation_id" => id, "turn_id" => turn_id}, action) do
    with :ok <- OwnerPreview.fields(conn, if(action == :retry, do: ["retry_key"], else: [])),
         :ok <- OwnerPreview.write_origin(conn),
         :ok <- OwnerPreview.rate(conn, action, 30),
         {:ok, ctx} <- OwnerPreview.authorize(conn, id),
         %Turn{chat_session_id: session_id} when session_id == ctx.session.id <-
           Chat.get_turn(ctx.scope, turn_id) do
      result =
        if action == :cancel,
          do: Chat.cancel_turn(ctx.scope, id, ctx.origin, turn_id),
          else: Chat.retry_turn(ctx.scope, id, ctx.origin, turn_id, conn.body_params["retry_key"])

      case result do
        {:ok, turn} ->
          json(conn, %{turn: OwnerPreview.turn(turn, ctx.session, conn)})

        {:ok, turn, _} ->
          conn |> put_status(202) |> json(%{turn: OwnerPreview.turn(turn, ctx.session, conn)})

        {:error, reason} ->
          OwnerPreview.error(conn, reason)
      end
    else
      {:error, reason} -> OwnerPreview.error(conn, reason)
      _ -> OwnerPreview.error(conn, :not_found)
    end
  end
end
