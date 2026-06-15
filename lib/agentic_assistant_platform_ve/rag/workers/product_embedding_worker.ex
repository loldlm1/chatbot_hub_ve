defmodule AgenticAssistantPlatformVe.RAG.Workers.ProductEmbeddingWorker do
  use Oban.Worker, queue: :embeddings, max_attempts: 3

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.ProductEmbeddings
  alias AgenticAssistantPlatformVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "product_id" => product_id}}) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case ProductEmbeddings.refresh_product_embedding(scope, product_id) do
      {:ok, _result} -> :ok
      {:error, %Error{retryable: true} = error} -> {:error, error.message}
      {:error, %Error{} = error} -> {:cancel, error.message}
      {:error, :not_found} -> {:cancel, "Product not found"}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  def enqueue(tenant_id, product_id, opts \\ []) do
    %{tenant_id: tenant_id, product_id: product_id}
    |> new(unique: [period: Keyword.get(opts, :unique_period, 60)])
    |> Oban.insert()
  end
end
