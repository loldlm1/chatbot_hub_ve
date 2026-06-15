defmodule AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.Knowledge.RagLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "RAG")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:reindex_form, to_form(%{"product_id" => ""}, as: :reindex))
     |> load_rag_data()}
  end

  @impl true
  def handle_event("reindex_product", %{"reindex" => %{"product_id" => product_id}}, socket) do
    with {:ok, _job} <-
           AdminOperations.enqueue_product_reindex(socket.assigns.scope, product_id) do
      AdminAudit.record_socket(socket, "admin.rag_reindex.product",
        tenant_id: socket.assigns.tenant.id,
        target_type: "catalog_product",
        target_id: product_id
      )

      {:noreply, socket |> put_flash(:info, "Product reindex job enqueued.") |> load_rag_data()}
    else
      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Product not found.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not enqueue reindex job.")}
    end
  end

  def handle_event("reindex_tenant", _params, socket) do
    with {:ok, count} <- AdminOperations.enqueue_tenant_reindex(socket.assigns.scope) do
      AdminAudit.record_socket(socket, "admin.rag_reindex.tenant",
        tenant_id: socket.assigns.tenant.id,
        target_type: "tenant",
        target_id: socket.assigns.tenant.id,
        metadata: %{jobs: count}
      )

      {:noreply,
       socket |> put_flash(:info, "#{count} product reindex jobs enqueued.") |> load_rag_data()}
    else
      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not enqueue tenant reindex jobs.")}
    end
  end

  defp load_rag_data(socket) do
    socket
    |> assign(:rag_summary, AdminOperations.rag_summary(socket.assigns.scope))
    |> assign(:products, Catalog.list_products(socket.assigns.scope, catalog_status: "active"))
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
        title="RAG index"
        subtitle={"#{@tenant.name} · derived chunk and embedding health"}
        back={~p"/admin/tenants/#{@tenant.id}/knowledge/catalog"}
      >
        <:actions>
          <button type="button" class="btn btn-primary btn-sm" phx-click="reindex_tenant">
            Reindex tenant
          </button>
        </:actions>
      </.admin_header>

      <div class="grid gap-4 lg:grid-cols-4">
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Embedding status</h2>
          <.count_table rows={@rag_summary.chunks_by_embedding_status} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Chunk status</h2>
          <.count_table rows={@rag_summary.chunks_by_status} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Models</h2>
          <.count_table rows={@rag_summary.chunks_by_model} />
        </section>
        <section class="rounded-lg border border-base-300 bg-base-100 p-4">
          <h2 class="font-semibold">Dimensions</h2>
          <.count_table rows={@rag_summary.chunks_by_dimension} />
        </section>
      </div>

      <section class="border-b border-base-300 pb-8" aria-labelledby="embedding-runtime-title">
        <div class="mb-3 flex flex-wrap items-start justify-between gap-3">
          <div>
            <h2 id="embedding-runtime-title" class="font-semibold">Embedding runtime</h2>
            <p class="text-xs text-base-content/60">
              Safe provider and index health for live LLM readiness.
            </p>
          </div>
          <.badge value={
            if @rag_summary.embedding_index.semantic_ready, do: "semantic_ready", else: "blocked"
          } />
        </div>
        <div class="grid gap-3 text-sm md:grid-cols-3">
          <div>
            <p class="text-base-content/60">Provider</p>
            <p class="font-mono text-xs">{@rag_summary.embedding_runtime.provider}</p>
          </div>
          <div>
            <p class="text-base-content/60">Model</p>
            <p class="truncate font-mono text-xs">{@rag_summary.embedding_runtime.model}</p>
          </div>
          <div>
            <p class="text-base-content/60">Serving</p>
            <p>{if @rag_summary.embedding_runtime.serving_running, do: "Running", else: "Stopped"}</p>
          </div>
          <div>
            <p class="text-base-content/60">Active local hash chunks</p>
            <p>{@rag_summary.embedding_index.active_local_hash_chunks}</p>
          </div>
          <div>
            <p class="text-base-content/60">Active pending chunks</p>
            <p>{@rag_summary.embedding_index.active_pending_chunks}</p>
          </div>
          <div>
            <p class="text-base-content/60">Active failed chunks</p>
            <p>{@rag_summary.embedding_index.active_failed_chunks}</p>
          </div>
        </div>
      </section>

      <section class="border-b border-base-300 pb-8" aria-labelledby="reindex-product-title">
        <h2 id="reindex-product-title" class="font-semibold">Reindex product</h2>
        <.form
          :let={f}
          for={@reindex_form}
          phx-submit="reindex_product"
          class="mt-4 flex flex-col gap-3 sm:flex-row sm:items-end"
        >
          <.input
            field={f[:product_id]}
            type="select"
            label="Product"
            options={product_options(@products)}
          />
          <button
            type="submit"
            class="btn btn-primary btn-sm w-full sm:w-auto"
            disabled={@products == []}
          >
            Enqueue
          </button>
        </.form>
      </section>

      <section aria-labelledby="rag-attention-title">
        <div>
          <h2 id="rag-attention-title" class="font-semibold">Failed or pending chunks</h2>
          <p class="mt-1 text-sm text-base-content/60">
            Safe error categories and derived chunk identifiers only.
          </p>
        </div>

        <div
          :if={@rag_summary.failed_chunks != [] || @rag_summary.pending_chunks != []}
          class="mt-4 grid gap-3 md:hidden"
        >
          <article
            :for={chunk <- @rag_summary.failed_chunks ++ @rag_summary.pending_chunks}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="font-semibold">
                  {chunk.catalog_product && chunk.catalog_product.name}
                </h3>
                <p class="mt-1 break-all font-mono text-xs text-base-content/60">
                  {chunk.chunk_key}
                </p>
              </div>
              <.badge value={chunk.embedding_status} />
            </div>
            <dl class="mt-3 grid gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Safe error</dt>
                <dd class="mt-0.5 break-words font-medium">
                  {chunk.embedding_error || "Unavailable"}
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Updated</dt>
                <dd class="mt-0.5 font-medium">{format_datetime(chunk.updated_at)}</dd>
              </div>
            </dl>
          </article>
        </div>

        <div
          :if={@rag_summary.failed_chunks != [] || @rag_summary.pending_chunks != []}
          class="mt-4 hidden overflow-x-auto md:block"
        >
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Product</th>
                <th>Key</th>
                <th>Status</th>
                <th>Error</th>
                <th>Updated</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={chunk <- @rag_summary.failed_chunks ++ @rag_summary.pending_chunks}>
                <td>{chunk.catalog_product && chunk.catalog_product.name}</td>
                <td class="font-mono text-xs">{chunk.chunk_key}</td>
                <td><.badge value={chunk.embedding_status} /></td>
                <td class="max-w-96 truncate">{chunk.embedding_error}</td>
                <td>{format_datetime(chunk.updated_at)}</td>
              </tr>
            </tbody>
          </table>
        </div>

        <.state_panel
          :if={@rag_summary.failed_chunks == [] && @rag_summary.pending_chunks == []}
          kind={:empty}
          title="No chunks need attention"
          message="No failed or pending chunk records are present for this tenant."
        />
      </section>
    </Layouts.app>
    """
  end

  defp product_options(products), do: Enum.map(products, &{&1.name, &1.id})
end
