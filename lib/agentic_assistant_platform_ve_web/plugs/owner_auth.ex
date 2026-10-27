defmodule AgenticAssistantPlatformVeWeb.Plugs.OwnerAuth do
  @moduledoc "Reloads active owner authority from the hashed database session."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.Accounts

  def init(opts), do: opts

  def call(conn, _) do
    case Accounts.get_user_by_session_token(get_session(conn, :owner_token)) do
      %{id: id, role: "owner", status: "active"} ->
        conn |> assign(:owner_id, id) |> assign(:owner_signed_in, true)

      _ ->
        conn = clear_session(conn)

        if AgenticAssistantPlatformVeWeb.OwnerResponse.json_request?(conn) do
          AgenticAssistantPlatformVeWeb.OwnerResponse.error(conn, :unauthorized)
        else
          conn |> Phoenix.Controller.redirect(to: "/owner/login") |> halt()
        end
    end
  end
end
