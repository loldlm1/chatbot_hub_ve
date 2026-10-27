defmodule AgenticAssistantPlatformVeWeb.OwnerPreview do
  @moduledoc "Fresh private-preview authority and its single encrypted cookie binding."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.{Accounts, Chat, RateLimit}
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.{ErrorHelpers, Projection}
  alias AgenticAssistantPlatformVeWeb.Endpoint

  def origin, do: Endpoint.url()

  def authority(conn) do
    with %{id: id, role: "owner", status: "active"} <-
           Accounts.get_user_by_session_token(get_session(conn, :owner_token)),
         true <- id == conn.assigns.owner_id,
         {:ok, owner, scope} <-
           OwnerConsole.preview_scope(id, conn.path_params["tenant_public_id"]) do
      {:ok, %{owner: owner, scope: scope, origin: origin()}}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :unauthorized}
    end
  end

  def authorize(conn, id) do
    with {:ok, ctx} <- authority(conn),
         %{
           "tenant_public_id" => tenant,
           "conversation_public_id" => conversation,
           "capability" => capability
         } = slot <- get_session(conn, :owner_preview),
         true <-
           map_size(slot) == 3 and tenant == ctx.scope.tenant_public_id and conversation == id,
         {:ok, session} <- Chat.authorize_conversation(ctx.scope, id, ctx.origin, capability) do
      {:ok, Map.put(ctx, :session, session)}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :preview_changed}
    end
  end

  def write_origin(conn) do
    if get_req_header(conn, "origin") == [origin()], do: :ok, else: {:error, :forbidden}
  end

  def fields(conn, allowed) do
    valid =
      if conn.method == "GET",
        do: Map.keys(conn.query_params) -- allowed == [] and conn.body_params == %{},
        else: conn.query_params == %{} and Map.keys(conn.body_params) -- allowed == []

    if valid, do: :ok, else: {:error, :invalid_request}
  end

  def rate(conn, action, limit) do
    key = {:owner_preview, conn.assigns.owner_id, conn.path_params["tenant_public_id"], action}

    case RateLimit.hit(key, 60_000, limit) do
      {:allow, _} -> :ok
      _ -> {:error, :rate_limited}
    end
  end

  def turn(turn, session, conn) do
    Projection.turn(turn, session)
    |> Map.put(:events, base(conn) <> "/#{session.public_id}/turns/#{turn.public_id}/events")
  end

  def base(conn),
    do: "/owner/stores/#{conn.path_params["tenant_public_id"]}/preview/conversations"

  def error(conn, :preview_changed) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(409, Jason.encode!(%{error: %{code: "preview_changed"}}))
    |> halt()
  end

  def error(conn, reason), do: ErrorHelpers.send_error(conn, reason)
end
