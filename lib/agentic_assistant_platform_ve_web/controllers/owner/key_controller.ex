defmodule AgenticAssistantPlatformVeWeb.Owner.KeyController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.OwnerResponse

  def create(conn, _),
    do:
      perform(conn, 201, fn attrs ->
        OwnerConsole.create_key(conn.assigns.owner_id, conn.assigns.store.public_id, attrs)
      end)

  def rotate(conn, %{"key_id" => id}),
    do:
      perform(conn, 201, fn attrs ->
        empty_action(attrs, fn ->
          OwnerConsole.rotate_key(conn.assigns.owner_id, conn.assigns.store.public_id, id)
        end)
      end)

  def revoke(conn, %{"key_id" => id}),
    do:
      perform(conn, 200, fn attrs ->
        empty_action(attrs, fn ->
          OwnerConsole.revoke_key(conn.assigns.owner_id, conn.assigns.store.public_id, id)
        end)
      end)

  defp perform(conn, status, fun) do
    if conn.query_params == %{} and OwnerResponse.json_request?(conn) do
      case fun.(conn.body_params) do
        {:ok, result} -> conn |> put_status(status) |> json(result)
        {:error, reason} -> OwnerResponse.error(conn, reason)
      end
    else
      OwnerResponse.error(conn, :invalid_request)
    end
  end

  defp empty_action(attrs, fun),
    do: if(attrs == %{}, do: fun.(), else: {:error, :invalid_request})
end
