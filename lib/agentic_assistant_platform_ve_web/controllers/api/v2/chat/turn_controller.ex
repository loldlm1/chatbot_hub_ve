defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.TurnController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.{ErrorHelpers, Projection}

  def create(conn, %{"id" => id} = params) do
    with true <- Map.keys(params) -- ["id", "input", "client_turn_id"] == [],
         :ok <- Projection.rate(conn, :turn, 30),
         {:ok, session} <- Projection.authorize(conn, id),
         {:ok, turn, _} <-
           Chat.submit_turn(
             conn.assigns.tenant_scope,
             session.public_id,
             conn.assigns.chat_origin,
             params["client_turn_id"],
             params["input"]
           ) do
      conn |> put_status(202) |> json(%{turn: Projection.turn(turn, session)})
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end

  def cancel(conn, %{"id" => id, "turn_id" => turn_id} = params) do
    with true <- Map.keys(params) -- ["id", "turn_id"] == [],
         :ok <- Projection.rate(conn, :cancel, 30),
         {:ok, session} <- Projection.authorize(conn, id),
         {:ok, turn} <-
           Chat.cancel_turn(conn.assigns.tenant_scope, id, conn.assigns.chat_origin, turn_id) do
      json(conn, %{turn: Projection.turn(turn, session)})
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end

  def retry(conn, %{"id" => id, "turn_id" => turn_id} = params) do
    with true <- Map.keys(params) -- ["id", "turn_id", "retry_key"] == [],
         :ok <- Projection.rate(conn, :retry, 30),
         {:ok, session} <- Projection.authorize(conn, id),
         {:ok, turn, _} <-
           Chat.retry_turn(
             conn.assigns.tenant_scope,
             id,
             conn.assigns.chat_origin,
             turn_id,
             params["retry_key"]
           ) do
      conn |> put_status(202) |> json(%{turn: Projection.turn(turn, session)})
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end
end
