defmodule AgenticAssistantPlatformVe.AgentRuntime.Tools.CatalogSearch do
  @moduledoc "Read-only native catalog tool; scope and credentials come only from the current run."
  use BeamWeaver.Tool
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.AgentRuntime.{CatalogEvidence, ExecutionContext, ToolPolicy}
  name("catalog_search")

  description(
    "Search this assistant's authorized catalog. Returns exact public facts and opaque product references; never writes commerce data."
  )

  schema do
    field :query, :string
  end

  injected(:context, :context)
  concurrent(false)

  @impl true
  def invoke(_, %{"query" => query, context: %{lease: lease}} = args, _)
      when is_binary(query) and byte_size(query) in 1..600 do
    if map_size(args) == 2 and String.valid?(query) do
      with {:ok, _} <- ToolPolicy.authorize(lease),
           {:ok, current} <- ExecutionContext.load(lease),
           {:ok, context} <-
             RAG.retrieve_products(current.scope, query,
               top_k: 5,
               use_chunks: true,
               use_embeddings: false
             ),
           {:ok, context} <- RAG.LiveFacts.enrich_retrieved(current.scope, context),
           {:ok, context} <- RAG.Traces.create_native(lease, context),
           {:ok, evidence} <- CatalogEvidence.capture(lease, context) do
        {:ok, evidence}
      else
        {:error, :profile_unavailable} -> {:error, :profile_unavailable}
        _ -> {:error, :catalog_unavailable}
      end
    else
      {:error, :invalid_catalog_query}
    end
  end

  def invoke(_, _, _), do: {:error, :invalid_catalog_query}
end
