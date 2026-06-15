defmodule AgenticAssistantPlatformVeWeb.Widget.FrameController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Widget

  def show(conn, params) do
    widget_kind = widget_kind(params)
    tenant_public_id = params["tenant_public_id"] || ""
    organization_public_id = params["organization_public_id"] || ""
    assistant_public_id = params["assistant_public_id"] || ""
    scope_public_id = scope_public_id(widget_kind, tenant_public_id, organization_public_id)
    preview = params["preview"] == "true"
    preview_config = if preview, do: preview_config(widget_kind, scope_public_id), else: nil

    preview_product_count =
      if preview, do: preview_product_count(params["preview_products"]), else: nil

    conn
    |> put_widget_headers(widget_kind, scope_public_id)
    |> render(:show,
      layout: false,
      widget_kind: widget_kind,
      tenant_public_id: tenant_public_id,
      organization_public_id: organization_public_id,
      assistant_public_id: assistant_public_id,
      preview: preview,
      preview_config: preview_config,
      preview_product_count: preview_product_count
    )
  end

  defp put_widget_headers(conn, widget_kind, scope_public_id) do
    conn
    |> put_resp_header(
      "content-security-policy",
      content_security_policy(widget_kind, scope_public_id)
    )
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("x-content-type-options", "nosniff")
  end

  defp content_security_policy(widget_kind, scope_public_id) do
    origins = active_origins(widget_kind, scope_public_id)

    [
      "default-src 'self'",
      "base-uri 'none'",
      "form-action 'none'",
      "script-src 'self'",
      "style-src 'self' 'unsafe-inline'",
      "connect-src 'self'",
      "img-src #{img_sources(origins)}",
      "font-src 'self'",
      "frame-ancestors #{frame_ancestors(origins)}"
    ]
    |> Enum.join("; ")
  end

  defp active_origins("tenant", tenant_public_id) do
    case Tenants.fetch_scope_by_public_id(tenant_public_id) do
      {:ok, scope} ->
        scope
        |> Tenants.list_origins()
        |> Enum.filter(&(&1.status == "active"))
        |> Enum.map(& &1.origin)

      {:error, _reason} ->
        []
    end
  end

  defp active_origins("organization", organization_public_id) do
    case Organizations.get_organization_by_public_id(organization_public_id) do
      %{status: "active"} = organization ->
        organization
        |> Organizations.list_origins()
        |> Enum.filter(&(&1.status == "active"))
        |> Enum.map(& &1.origin)

      _other ->
        []
    end
  end

  defp active_origins(_widget_kind, _public_id), do: []

  defp img_sources(origins) do
    ["'self'", "https:", "data:" | origins]
    |> Enum.uniq()
    |> Enum.join(" ")
  end

  defp frame_ancestors(origins) do
    ["'self'" | origins]
    |> Enum.uniq()
    |> Enum.join(" ")
  end

  defp preview_config("tenant", tenant_public_id) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, config} <- Widget.public_config(scope) do
      Jason.encode!(config)
    else
      _error -> nil
    end
  end

  defp preview_config("organization", organization_public_id) do
    with %{status: "active"} = organization <-
           Organizations.get_organization_by_public_id(organization_public_id),
         {:ok, config} <- OrganizationWidget.public_config(organization) do
      Jason.encode!(config)
    else
      _error -> nil
    end
  end

  defp preview_config(_widget_kind, _public_id), do: nil

  defp widget_kind(%{"widget_kind" => "organization"}), do: "organization"

  defp widget_kind(%{"organization_public_id" => organization_public_id})
       when is_binary(organization_public_id) and organization_public_id != "",
       do: "organization"

  defp widget_kind(_params), do: "tenant"

  defp scope_public_id("organization", _tenant_public_id, organization_public_id),
    do: organization_public_id

  defp scope_public_id(_widget_kind, tenant_public_id, _organization_public_id),
    do: tenant_public_id

  defp preview_product_count(value) do
    case Integer.parse(to_string(value || "")) do
      {count, _rest} when count in 1..5 -> count
      _other -> 3
    end
  end
end
