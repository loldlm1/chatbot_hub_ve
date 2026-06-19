defmodule Mix.Tasks.Rag.ReindexChunks do
  use Mix.Task

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants

  @shortdoc "Queues or runs product chunk reindexing for a tenant"
  @requirements ["app.start"]
  @default_limit 1_000
  @max_limit 5_000

  @impl true
  def run(args) do
    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_id: :integer,
          tenant_public_id: :string,
          limit: :integer,
          dry_run: :boolean,
          inline: :boolean,
          unique_period: :integer
        ],
        aliases: [l: :limit]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    scope = scope!(opts)
    limit = limit!(opts)
    products = products(scope, limit)
    active_count = active_product_count(scope)

    cond do
      Keyword.get(opts, :dry_run, false) ->
        print_summary("dry_run", scope, %{
          active_products: active_count,
          selected_products: length(products),
          limit: limit,
          queued: 0,
          indexed: 0,
          failed: 0,
          chunks: 0,
          embedded: 0,
          skipped: 0,
          deleted: 0
        })

      Keyword.get(opts, :inline, false) ->
        summary =
          products
          |> Enum.map(&run_inline(scope, &1))
          |> Enum.reduce(base_summary(active_count, length(products), limit), &merge_inline/2)

        print_summary("inline", scope, summary)

      true ->
        summary =
          products
          |> Enum.map(&enqueue(scope, &1, opts))
          |> Enum.reduce(base_summary(active_count, length(products), limit), &merge_enqueue/2)

        print_summary("enqueue", scope, summary)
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

  defp limit!(opts) do
    limit = Keyword.get(opts, :limit, @default_limit)

    cond do
      limit < 1 ->
        Mix.raise("--limit must be greater than 0")

      limit > @max_limit ->
        Mix.raise("--limit must be <= #{@max_limit}")

      true ->
        limit
    end
  end

  defp run_inline(scope, product) do
    case RAG.refresh_product_chunks(scope, product) do
      {:ok, result} ->
        {:ok,
         %{
           chunks: length(result.chunks || []),
           embedded: Map.get(result, :embedded, 0),
           skipped: Map.get(result, :skipped, 0),
           deleted: Map.get(result, :deleted, 0)
         }}

      {:error, reason} ->
        {:error, safe_reason(reason)}
    end
  end

  defp enqueue(scope, product, opts) do
    worker_opts =
      opts
      |> Keyword.take([:unique_period])
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    case ProductChunkIndexWorker.enqueue(scope.tenant_id, product.id, worker_opts) do
      {:ok, _job} ->
        :ok

      {:error, reason} ->
        {:error, safe_reason(reason)}
    end
  end

  defp products(scope, limit) do
    ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> where([product], product.catalog_status == "active")
    |> order_by([product], asc: product.name, asc: product.id)
    |> limit(^limit)
    |> Repo.all()
  end

  defp active_product_count(scope) do
    ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> where([product], product.catalog_status == "active")
    |> Repo.aggregate(:count, :id)
  end

  defp base_summary(active_count, selected_count, limit) do
    %{
      active_products: active_count,
      selected_products: selected_count,
      limit: limit,
      queued: 0,
      indexed: 0,
      failed: 0,
      chunks: 0,
      embedded: 0,
      skipped: 0,
      deleted: 0
    }
  end

  defp merge_inline({:ok, result}, summary) do
    summary
    |> Map.update!(:indexed, &(&1 + 1))
    |> Map.update!(:chunks, &(&1 + result.chunks))
    |> Map.update!(:embedded, &(&1 + result.embedded))
    |> Map.update!(:skipped, &(&1 + result.skipped))
    |> Map.update!(:deleted, &(&1 + result.deleted))
  end

  defp merge_inline({:error, reason}, summary) do
    Mix.shell().error("rag_reindex inline_error=#{reason}")
    Map.update!(summary, :failed, &(&1 + 1))
  end

  defp merge_enqueue(:ok, summary), do: Map.update!(summary, :queued, &(&1 + 1))

  defp merge_enqueue({:error, reason}, summary) do
    Mix.shell().error("rag_reindex enqueue_error=#{reason}")
    Map.update!(summary, :failed, &(&1 + 1))
  end

  defp print_summary(mode, scope, summary) do
    Mix.shell().info(
      "rag_reindex mode=#{mode} tenant_public_id=#{scope.tenant_public_id} " <>
        "active_products=#{summary.active_products} selected_products=#{summary.selected_products} " <>
        "limit=#{summary.limit} queued=#{summary.queued} indexed=#{summary.indexed} " <>
        "failed=#{summary.failed} chunks=#{summary.chunks} embedded=#{summary.embedded} " <>
        "skipped=#{summary.skipped} deleted=#{summary.deleted}"
    )

    if summary.failed > 0 do
      Mix.raise("rag_reindex_failed=#{summary.failed}")
    end
  end

  defp safe_reason(%Ecto.Changeset{}), do: "changeset_error"

  defp safe_reason(%{__struct__: module}) when is_atom(module) do
    module |> Module.split() |> List.last() |> Macro.underscore()
  end

  defp safe_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_reason(_reason), do: "unknown_error"
end
