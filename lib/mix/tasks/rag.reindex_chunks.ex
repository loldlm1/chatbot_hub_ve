defmodule Mix.Tasks.Rag.ReindexChunks do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker
  alias AgenticAssistantPlatformVe.Tenants

  @shortdoc "Queues or runs product chunk reindexing for a tenant"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_id: :integer,
          tenant_public_id: :string,
          limit: :integer,
          dry_run: :boolean,
          inline: :boolean
        ],
        aliases: [l: :limit]
      )

    scope = scope!(opts)
    products = products(scope, opts)

    cond do
      Keyword.get(opts, :dry_run, false) ->
        Mix.shell().info("dry-run: tenant_id=#{scope.tenant_id} products=#{length(products)}")

      Keyword.get(opts, :inline, false) ->
        Enum.each(products, &run_inline(scope, &1))

      true ->
        Enum.each(products, &enqueue(scope, &1))
    end
  end

  defp scope!(opts) do
    cond do
      tenant_id = Keyword.get(opts, :tenant_id) ->
        tenant_id
        |> Tenants.get_tenant!()
        |> Tenants.scope_for_tenant()

      public_id = Keyword.get(opts, :tenant_public_id) ->
        case Tenants.fetch_scope_by_public_id(public_id) do
          {:ok, scope} -> scope
          {:error, :not_found} -> Mix.raise("Tenant public id not found: #{public_id}")
        end

      true ->
        Mix.raise("Pass --tenant-id or --tenant-public-id")
    end
  end

  defp products(scope, opts) do
    scope
    |> Catalog.list_products(catalog_status: "active")
    |> Enum.take(Keyword.get(opts, :limit, 1_000))
  end

  defp run_inline(scope, product) do
    case RAG.refresh_product_chunks(scope, product) do
      {:ok, result} ->
        Mix.shell().info(
          "indexed product_id=#{product.id} chunks=#{length(result.chunks)} embedded=#{result.embedded}"
        )

      {:error, reason} ->
        Mix.shell().error("failed product_id=#{product.id} reason=#{inspect(reason)}")
    end
  end

  defp enqueue(scope, product) do
    case ProductChunkIndexWorker.enqueue(scope.tenant_id, product.id) do
      {:ok, _job} ->
        Mix.shell().info("queued product_id=#{product.id}")

      {:error, reason} ->
        Mix.shell().error("failed product_id=#{product.id} reason=#{inspect(reason)}")
    end
  end
end
