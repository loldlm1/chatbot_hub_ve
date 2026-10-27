defmodule AgenticAssistantPlatformVeWeb.Owner.StoresController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole

  def index(conn, params) do
    case OwnerConsole.list_stores(conn.assigns.owner_id, params) do
      {:ok, page} ->
        render(
          conn,
          :stores,
          Map.merge(page, %{page_title: "Stores", error: nil, notice: conn.assigns.flash["info"]})
        )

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

  def create(conn, _) do
    attrs = Map.drop(conn.body_params, ["_csrf_token"])

    result =
      if conn.query_params == %{},
        do: OwnerConsole.create_store(conn.assigns.owner_id, attrs),
        else: {:error, :invalid_request}

    case result do
      {:ok, store} ->
        conn
        |> put_flash(:info, "Store created.")
        |> redirect(to: "/owner/stores/" <> store.public_id <> "/setup")

      {:error, :validation} ->
        {:ok, data} = OwnerConsole.list_stores(conn.assigns.owner_id)

        conn
        |> put_status(422)
        |> render(
          :stores,
          Map.merge(data, %{
            page_title: "Stores",
            error: "Use a store name between 2 and 160 characters.",
            form: %{"section" => "store", "values" => Map.take(attrs, ["name"])}
          })
        )

      {:error, reason} ->
        AgenticAssistantPlatformVeWeb.OwnerResponse.error(conn, reason)
    end
  end
end
