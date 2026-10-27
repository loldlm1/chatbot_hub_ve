defmodule AgenticAssistantPlatformVeWeb.Owner.StoresController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole

  def index(conn, params) do
    case OwnerConsole.list_stores(conn.assigns.owner_id, params) do
      {:ok, page} ->
        render(conn, :stores, Map.merge(page, %{page_title: "Stores", error: nil}))

      {:error, _} ->
        conn
        |> put_status(400)
        |> render(:stores,
          page_title: "Stores",
          stores: [],
          q: "",
          next_cursor: nil,
          error: "Use a shorter store name and try again."
        )
    end
  end
end
