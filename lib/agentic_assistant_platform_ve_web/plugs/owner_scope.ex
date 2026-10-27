defmodule AgenticAssistantPlatformVeWeb.Plugs.OwnerScope do
  @moduledoc "Resolves selected store through fresh global owner authority."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.OwnerResponse

  def init(opts), do: opts

  def call(conn, _) do
    case OwnerConsole.fetch_store(conn.assigns.owner_id, conn.params["tenant_public_id"]) do
      {:ok, store} ->
        conn =
          case get_session(conn, :owner_preview) do
            %{"tenant_public_id" => tenant} when tenant != store.public_id ->
              delete_session(conn, :owner_preview)

            _ ->
              conn
          end

        assign(conn, :store, store)

      {:error, reason} ->
        OwnerResponse.error(conn, reason)
    end
  end
end
