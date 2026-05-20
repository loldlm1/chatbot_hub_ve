defmodule ChatbotHubVeWeb.Widget.FrameController do
  use ChatbotHubVeWeb, :controller

  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Widget

  def show(conn, params) do
    tenant_public_id = params["tenant_public_id"] || ""
    preview = params["preview"] == "true"
    preview_config = if preview, do: preview_config(tenant_public_id), else: nil

    preview_product_count =
      if preview, do: preview_product_count(params["preview_products"]), else: nil

    conn
    |> put_widget_headers(tenant_public_id)
    |> render(:show,
      layout: false,
      tenant_public_id: tenant_public_id,
      preview: preview,
      preview_config: preview_config,
      preview_product_count: preview_product_count
    )
  end

  defp put_widget_headers(conn, tenant_public_id) do
    conn
    |> put_resp_header("content-security-policy", content_security_policy(tenant_public_id))
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("x-content-type-options", "nosniff")
  end

  defp content_security_policy(tenant_public_id) do
    origins = active_origins(tenant_public_id)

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

  defp active_origins(tenant_public_id) do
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

  defp preview_config(tenant_public_id) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, config} <- Widget.public_config(scope) do
      Jason.encode!(config)
    else
      _error -> nil
    end
  end

  defp preview_product_count(value) do
    case Integer.parse(to_string(value || "")) do
      {count, _rest} when count in 1..5 -> count
      _other -> 3
    end
  end
end
