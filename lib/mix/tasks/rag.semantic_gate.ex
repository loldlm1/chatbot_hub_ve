defmodule Mix.Tasks.Rag.SemanticGate do
  use Mix.Task

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health
  alias AgenticAssistantPlatformVe.Tenants

  @shortdoc "Checks semantic RAG readiness for a tenant"

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [tenant_public_id: :string],
        aliases: [t: :tenant_public_id]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) ||
        Mix.raise("Pass --tenant-public-id ten_...")

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id) do
      runtime = Health.runtime_summary()
      index = Health.tenant_index_summary(scope)

      Mix.shell().info("semantic_expected=#{runtime.semantic_expected}")
      Mix.shell().info("provider=#{runtime.provider}")
      Mix.shell().info("model=#{runtime.model}")
      Mix.shell().info("dimensions=#{runtime.dimensions}")
      Mix.shell().info("serving_name=#{runtime.serving_name}")
      Mix.shell().info("serving_running=#{runtime.serving_running}")
      Mix.shell().info("serving_state=#{runtime.serving_state}")
      Mix.shell().info("active_product_count=#{index.active_product_count}")
      Mix.shell().info("active_products_with_chunks=#{index.active_products_with_chunks}")
      Mix.shell().info("active_products_missing_chunks=#{index.active_products_missing_chunks}")
      Mix.shell().info("active_local_hash_chunks=#{index.active_local_hash_chunks}")
      Mix.shell().info("active_pending_chunks=#{index.active_pending_chunks}")
      Mix.shell().info("active_failed_chunks=#{index.active_failed_chunks}")
      Mix.shell().info("chunks_by_embedding_status=#{inspect(index.chunks_by_embedding_status)}")
      Mix.shell().info("chunks_by_model=#{inspect(index.chunks_by_model)}")
      Mix.shell().info("chunks_by_dimension=#{inspect(index.chunks_by_dimension)}")
      Mix.shell().info("readiness_reason=#{index.readiness_reason}")

      if index.semantic_ready do
        Mix.shell().info("semantic_rag_ready=true")
      else
        Mix.raise("semantic_rag_ready=false reason=#{index.readiness_reason}")
      end
    else
      {:error, :not_found} -> Mix.raise("tenant not found")
    end
  end
end
