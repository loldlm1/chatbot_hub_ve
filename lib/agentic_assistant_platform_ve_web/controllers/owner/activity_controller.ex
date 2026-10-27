defmodule AgenticAssistantPlatformVeWeb.Owner.ActivityController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.OwnerResponse

  def show(conn, _) do
    case OwnerConsole.activity(
           conn.assigns.owner_id,
           conn.assigns.store.public_id,
           conn.query_params
         ) do
      {:ok, data} ->
        render(conn, :activity, Map.merge(data, %{page_title: "Activity", active_tab: :activity}))

      {:error, reason} ->
        OwnerResponse.error(conn, reason)
    end
  end
end
