defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.Knowledge.CatalogLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Ecommerce.PriceReference
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Catalog")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:filters, %{})}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(:filters, clean_filters(params)) |> load_products()}
  end

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply,
     push_patch(socket,
       to:
         ~p"/admin/tenants/#{socket.assigns.tenant.id}/knowledge/catalog?#{filter_query(filters)}"
     )}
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
    |> Map.new(fn {key, value} -> {catalog_filter_key(key), value} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp catalog_filter_key("search"), do: :search
  defp catalog_filter_key("catalog_status"), do: :catalog_status

  defp filter_query(filters) do
    filters
    |> clean_filters()
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      tenant_workspace={@tenant_workspace}
      section={:admin}
    >
      <.admin_header
        title="Catalog"
        subtitle={"#{@tenant.name} · read-only derived product documents"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:actions>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/integrations/sync-runs"}
            class="btn btn-outline btn-sm"
          >
            Sync runs
          </.link>
          <.link
            navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/rag"}
            class="btn btn-outline btn-sm"
          >
            RAG
          </.link>
        </:actions>
      </.admin_header>

      <.form :let={f} for={%{}} as={:filters} phx-change="filter">
        <.filter_bar
          id="catalog-filters"
          title="Catalog filters"
          summary="Search safe product names, SKUs, and catalog status."
        >
          <:actions>
            <.link
              patch={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
              class="btn btn-ghost btn-sm"
            >
              Reset
            </.link>
          </:actions>
          <.input
            field={f[:search]}
            label="Search"
            value={@filters[:search] || ""}
            phx-debounce="250"
          />
          <.input
            field={f[:catalog_status]}
            type="select"
            label="Status"
            options={select_options("All", ProductDocument.catalog_statuses())}
            value={@filters[:catalog_status] || ""}
          />
        </.filter_bar>
      </.form>

      <section aria-labelledby="catalog-results-title">
        <div>
          <h2 id="catalog-results-title" class="font-semibold">Product results</h2>
          <p class="mt-1 text-sm text-base-content/60">
            {length(@products)} products in the current bounded view.
          </p>
        </div>

        <div :if={@products != []} class="mt-4 grid gap-3 md:hidden">
          <article
            :for={product <- @products}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
            data-catalog-product={product.id}
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="font-semibold">{product.name}</h3>
                <p class="mt-1 break-all font-mono text-xs text-base-content/60">{product.sku}</p>
              </div>
              <.badge value={product.catalog_status} />
            </div>
            <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Availability</dt>
                <dd class="mt-0.5 font-medium">{if product.in_stock, do: "In stock", else: "Out"}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Embedding</dt>
                <dd class="mt-0.5"><.badge value={product.embedding_status} /></dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Price</dt>
                <dd class="mt-0.5 font-medium">{price(product)}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Reference</dt>
                <dd class="mt-0.5 font-medium">{reference_price(product)}</dd>
              </div>
            </dl>
            <.link
              navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog/#{product.id}"}
              class="btn btn-outline btn-sm mt-3 w-full"
            >
              Open product
            </.link>
          </article>
        </div>

        <div :if={@products != []} class="mt-4 hidden overflow-x-auto md:block">
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Name</th>
                <th>SKU</th>
                <th>Status</th>
                <th>Stock</th>
                <th>Price</th>
                <th>Reference</th>
                <th>Rate</th>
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
                <td>{reference_price(product)}</td>
                <td>{exchange_rate(product)}</td>
                <td><.badge value={product.embedding_status} /></td>
                <td class="text-right">
                  <.link
                    navigate={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog/#{product.id}"}
                    class="btn btn-ghost btn-sm"
                  >
                    Open
                  </.link>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <.state_panel
          :if={@products == []}
          kind={:empty}
          title="No matching products"
          message="Reset the filters or run a catalog sync from Integrations."
        />
      </section>
    </Layouts.app>
    """
  end

  defp select_options(label, values),
    do: [{label, ""} | Enum.map(values, &{String.capitalize(&1), &1})]

  defp price(product) do
    case {product.currency, product.price_min, product.price_max} do
      {currency, nil, nil} -> currency || "-"
      {currency, min, nil} -> "#{currency} #{decimal(min)}"
      {currency, min, max} when min == max -> "#{currency} #{decimal(min)}"
      {currency, min, max} -> "#{currency} #{decimal(min)}-#{decimal(max)}"
    end
  end

  defp reference_price(product) do
    ref = PriceReference.from_product_document(product)

    case {ref["reference_currency"], PriceReference.reference_price_text(ref)} do
      {currency, price} when is_binary(currency) and is_binary(price) -> "#{currency} #{price}"
      _other -> "-"
    end
  end

  defp exchange_rate(product) do
    ref = PriceReference.from_product_document(product)

    case {product.currency, ref["reference_currency"], ref["exchange_rate"]} do
      {currency, reference_currency, rate}
      when is_binary(currency) and is_binary(reference_currency) and is_binary(rate) ->
        "#{currency} #{rate} / #{reference_currency} 1"

      _other ->
        "-"
    end
  end

  defp decimal(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp decimal(value), do: to_string(value)
end
