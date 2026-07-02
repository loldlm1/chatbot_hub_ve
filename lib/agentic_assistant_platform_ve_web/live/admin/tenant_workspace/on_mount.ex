defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OnMount do
  use AgenticAssistantPlatformVeWeb, :verified_routes

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4]

  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  def on_mount(:default, %{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    section = section_for_action(Map.get(socket.assigns, :live_action))

    {:cont,
     socket
     |> assign(:tenant_workspace, presentation(tenant, section))
     |> attach_hook(:tenant_workspace_path, :handle_params, &assign_current_section/3)}
  end

  def presentation(%Tenant{} = tenant, section) do
    %{
      tenant_id: tenant.id,
      name: tenant.name,
      public_id: tenant.public_id,
      status: tenant.status,
      tier: tenant.tier,
      health: health(tenant.status),
      section: section,
      sections: sections(tenant.id)
    }
  end

  defp assign_current_section(_params, uri, socket) do
    section = uri |> URI.parse() |> Map.get(:path) |> section_for_path()
    workspace = Map.put(socket.assigns.tenant_workspace, :section, section)
    {:cont, assign(socket, :tenant_workspace, workspace)}
  end

  defp sections(tenant_id) do
    [
      %{
        key: :overview,
        label: "Overview",
        icon: "hero-rectangle-group",
        href: ~p"/admin/tenants/#{tenant_id}"
      },
      %{
        key: :conversations,
        label: "Conversations",
        icon: "hero-chat-bubble-left-right",
        href: ~p"/admin/tenants/#{tenant_id}/conversations"
      },
      %{
        key: :llm_operations,
        label: "LLM Operations",
        icon: "hero-command-line",
        href: ~p"/admin/tenants/#{tenant_id}/llm-operations"
      },
      %{
        key: :workflows,
        label: "Workflows",
        icon: "hero-squares-2x2",
        href: ~p"/admin/tenants/#{tenant_id}/workflows"
      },
      %{
        key: :knowledge,
        label: "Knowledge",
        icon: "hero-circle-stack",
        href: ~p"/admin/tenants/#{tenant_id}/knowledge/catalog"
      },
      %{
        key: :integrations,
        label: "Integrations",
        icon: "hero-arrows-right-left",
        href: ~p"/admin/tenants/#{tenant_id}/integrations/connections"
      },
      %{
        key: :settings,
        label: "Settings",
        icon: "hero-cog-6-tooth",
        href: ~p"/admin/tenants/#{tenant_id}/settings"
      }
    ]
  end

  defp section_for_action(action)
       when action in [:conversation, :conversations, :turn],
       do: :conversations

  defp section_for_action(action) when action in [:attempt, :llm_operations], do: :llm_operations
  defp section_for_action(:workflows), do: :workflows

  defp section_for_action(action) when action in [:catalog, :catalog_product, :rag],
    do: :knowledge

  defp section_for_action(action) when action in [:connections, :sync_runs], do: :integrations
  defp section_for_action(action) when action in [:api_keys, :settings], do: :settings
  defp section_for_action(_action), do: :overview

  defp section_for_path(nil), do: :overview

  defp section_for_path(path) do
    cond do
      String.contains?(path, "/conversations") or String.contains?(path, "/turns/") ->
        :conversations

      String.contains?(path, "/llm-operations") or String.contains?(path, "/attempts/") ->
        :llm_operations

      String.contains?(path, "/workflows") ->
        :workflows

      String.contains?(path, "/knowledge/") ->
        :knowledge

      String.contains?(path, "/integrations/") ->
        :integrations

      String.contains?(path, "/settings") ->
        :settings

      true ->
        :overview
    end
  end

  defp health("active"), do: %{label: "Active", value: "active", tone: :success}
  defp health("disabled"), do: %{label: "Disabled", value: "disabled", tone: :error}
  defp health(_status), do: %{label: "Needs review", value: "attention", tone: :warning}
end
