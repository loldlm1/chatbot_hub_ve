defmodule AgenticAssistantPlatformVeWeb.Owner.AssistantController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVeWeb.OwnerPreview

  def show(conn, _) do
    readiness =
      with {:ok, _, scope} <-
             OwnerConsole.preview_scope(conn.assigns.owner_id, conn.assigns.store.public_id),
           true <- Tenants.origin_allowed?(scope, OwnerPreview.origin()),
           do: :ready

    {ready, status} =
      case readiness do
        :ready ->
          {true,
           "Start a fresh preview of the shopper assistant. Sending a message uses the configured provider and may incur cost."}

        {:error, :tenant_inactive} ->
          {false, "This store is inactive. Assistant testing is unavailable."}

        _ ->
          {false,
           "Add this dashboard’s exact origin in Setup before starting a preview. Provider setup remains a private operation."}
      end

    render(conn, :assistant,
      page_title: "Assistant",
      active_tab: :assistant,
      preview_ready: ready,
      preview_status: status,
      preview_base: OwnerPreview.base(conn)
    )
  end
end
