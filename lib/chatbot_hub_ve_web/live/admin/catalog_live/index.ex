defmodule ChatbotHubVeWeb.Admin.CatalogLive.Index do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Catalog")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:filters, %{})
     |> load_products()}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply, socket |> assign(:filters, clean_filters(filters)) |> load_products()}
  end

  defp load_products(socket) do
    assign(
      socket,
      :products,
      Catalog.list_products(socket.assigns.scope, Map.to_list(socket.assigns.filters))
    )
  end

  defp clean_filters(filters) do
    filters
    |> Map.take(["search", "catalog_status"])
    |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_operator={@current_operator} section={:admin}>
      <.admin_header title="Catalog" subtitle={@tenant.name} back={~p"/admin/tenants/#{@tenant.id}"}>
        <:actions>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/sync-runs"} class="btn btn-outline btn-sm">
            Sync runs
          </.link>
          <.link navigate={~p"/admin/tenants/#{@tenant.id}/rag"} class="btn btn-outline btn-sm">
            RAG
          </.link>
        </:actions>
      </.admin_header>

      <.form
        :let={f}
        for={%{}}
        as={:filters}
        phx-change="filter"
        class="flex flex-wrap gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <.input field={f[:search]} label="Search" value={@filters[:search] || ""} />
        <.input
          field={f[:catalog_status]}
          type="select"
          label="Status"
          options={select_options("All", ProductDocument.catalog_statuses())}
          value={@filters[:catalog_status] || ""}
        />
      </.form>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Name</th>
              <th>SKU</th>
              <th>Status</th>
              <th>Stock</th>
              <th>Price</th>
              <th>Embedding</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={product <- @products}>
              <td>{product.name}</td>
              <td class="font-mono text-xs">{product.sku}</td>
              <td><.badge value={product.catalog_status} /></td>
              <td>{if product.in_stock, do: "In stock", else: "Out"}</td>
              <td>{price(product)}</td>
              <td><.badge value={product.embedding_status} /></td>
              <td class="text-right">
                <.link
                  navigate={~p"/admin/tenants/#{@tenant.id}/catalog/#{product.id}"}
                  class="btn btn-ghost btn-xs"
                >
                  Open
                </.link>
              </td>
            </tr>
            <tr :if={@products == []}>
              <td colspan="7" class="text-base-content/60">No products match these filters.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

  defp select_options(label, values),
    do: [{label, ""} | Enum.map(values, &{String.capitalize(&1), &1})]

  defp price(product) do
    case {product.currency, product.price_min, product.price_max} do
      {currency, nil, nil} -> currency || "-"
      {currency, min, nil} -> "#{currency} #{min}"
      {currency, min, max} when min == max -> "#{currency} #{min}"
      {currency, min, max} -> "#{currency} #{min}-#{max}"
    end
  end
end
