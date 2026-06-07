defmodule ChatbotHubVeWeb.Admin.CatalogLive.Show do
  use ChatbotHubVeWeb, :live_view

  import ChatbotHubVeWeb.AdminComponents

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Ecommerce.PriceReference
  alias ChatbotHubVe.RAG.Chunks
  alias ChatbotHubVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id, "product_id" => product_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)
    product = Catalog.get_product(scope, product_id)

    if product do
      {:ok,
       socket
       |> assign(:page_title, product.name)
       |> assign(:tenant, tenant)
       |> assign(:scope, scope)
       |> assign(:product, product)
       |> assign(:chunks, Chunks.list_chunks(scope, catalog_product_id: product.id))}
    else
      {:ok,
       socket
       |> put_flash(:error, "Product not found.")
       |> push_navigate(to: ~p"/admin/tenants/#{tenant.id}/knowledge/catalog")}
    end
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
        title={@product.name}
        subtitle={@product.external_id}
        back={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
      />

      <div class="grid gap-4 lg:grid-cols-2">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Product</h2>
          <dl class="mt-4 grid grid-cols-2 gap-3 text-sm">
            <dt class="text-base-content/60">Status</dt>
            <dd><.badge value={@product.catalog_status} /></dd>
            <dt class="text-base-content/60">Source status</dt>
            <dd>{@product.source_status}</dd>
            <dt class="text-base-content/60">SKU</dt>
            <dd class="font-mono text-xs">{@product.sku}</dd>
            <dt class="text-base-content/60">URL</dt>
            <dd>
              <a :if={@product.url} href={@product.url} class="link" target="_blank" rel="noreferrer">
                Open product
              </a>
            </dd>
            <dt class="text-base-content/60">Checksum</dt>
            <dd class="break-all font-mono text-xs">{@product.source_checksum}</dd>
            <dt class="text-base-content/60">Synced</dt>
            <dd>{format_datetime(@product.synced_at)}</dd>
            <dt class="text-base-content/60">Embedding</dt>
            <dd><.badge value={@product.embedding_status} /></dd>
          </dl>
        </section>

        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Price reference</h2>
          <dl class="mt-4 grid grid-cols-2 gap-3 text-sm">
            <dt class="text-base-content/60">Local price</dt>
            <dd>{price(@product)}</dd>
            <dt class="text-base-content/60">Reference price</dt>
            <dd>{reference_price(@product)}</dd>
            <dt class="text-base-content/60">Exchange rate</dt>
            <dd>{exchange_rate(@product)}</dd>
            <dt class="text-base-content/60">Exchange rate updated</dt>
            <dd>{reference_value(@product, "exchange_rate_updated_at")}</dd>
            <dt class="text-base-content/60">Price updated</dt>
            <dd>{reference_value(@product, "price_updated_at")}</dd>
          </dl>
        </section>
      </div>

      <section class="rounded-lg border border-base-300 bg-base-100 p-4">
        <h2 class="font-semibold">Safe metadata</h2>
        <pre class="mt-4 overflow-x-auto whitespace-pre-wrap break-words rounded bg-base-200 p-3 text-xs">{safe_json(@product.metadata || %{})}</pre>
      </section>

      <section class="rounded-lg border border-base-300 bg-base-100">
        <div class="border-b border-base-300 p-4">
          <h2 class="font-semibold">RAG chunks</h2>
        </div>
        <table class="table table-sm">
          <thead>
            <tr>
              <th>Key</th>
              <th>Kind</th>
              <th>Status</th>
              <th>Embedding</th>
              <th>Model</th>
              <th>Updated</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={chunk <- @chunks}>
              <td class="font-mono text-xs">{chunk.chunk_key}</td>
              <td>{chunk.chunk_kind}</td>
              <td><.badge value={chunk.chunk_status} /></td>
              <td><.badge value={chunk.embedding_status} /></td>
              <td class="text-xs">{chunk.embedding_model}</td>
              <td>{format_datetime(chunk.updated_at)}</td>
            </tr>
            <tr :if={@chunks == []}>
              <td colspan="6" class="text-base-content/60">No chunks indexed for this product.</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end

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

  defp reference_value(product, key) do
    product
    |> PriceReference.from_product_document()
    |> Map.get(key)
    |> present_or_dash()
  end

  defp present_or_dash(value) when is_binary(value) do
    if String.trim(value) == "", do: "-", else: value
  end

  defp present_or_dash(nil), do: "-"
  defp present_or_dash(value), do: to_string(value)

  defp decimal(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp decimal(value), do: to_string(value)
end
