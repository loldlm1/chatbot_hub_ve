defmodule Mix.Tasks.Rag.SemanticGate do
  use Mix.Task

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health
  alias AgenticAssistantPlatformVe.Tenants

  @shortdoc "Checks semantic RAG readiness for a tenant"

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [tenant_public_id: :string],
        aliases: [t: :tenant_public_id]
      )

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) ||
        Mix.raise("Pass --tenant-public-id ten_...")

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id) do
      runtime = Health.runtime_summary()
      index = Health.tenant_index_summary(scope)

      Mix.shell().info("semantic_expected=#{runtime.semantic_expected}")
      Mix.shell().info("provider=#{runtime.provider}")
      Mix.shell().info("model=#{runtime.model}")
      Mix.shell().info("serving_running=#{runtime.serving_running}")
      Mix.shell().info("active_local_hash_chunks=#{index.active_local_hash_chunks}")
      Mix.shell().info("active_pending_chunks=#{index.active_pending_chunks}")
      Mix.shell().info("active_failed_chunks=#{index.active_failed_chunks}")

      if index.semantic_ready do
        Mix.shell().info("semantic_rag_ready=true")
      else
        Mix.raise("semantic_rag_ready=false")
      end
    else
      {:error, :not_found} -> Mix.raise("tenant not found")
    end
  end
end
