defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Registry do
  @moduledoc """
  App-managed system tool registry for workflow grants.

  The registry wraps the current provider-facing `LLM.Tools` specs and adds
  workflow authorization metadata. It does not execute tools.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition
  alias AgenticAssistantPlatformVe.LLM.Tools, as: LLMTools

  @source "app_managed"
  @source_ref "AgenticAssistantPlatformVe.LLM.Tools"
  @argument_policy "validate_before_execution"
  @result_projection "safe_tool_metadata"

  @metadata %{
    "search_catalog" => %{
      schema_version: "storefront_catalog_search_v1",
      handler_ref: "AgenticAssistantPlatformVe.LLM.ToolPlanExecutor.search_catalog",
      tags: ["catalog", "storefront", "rag"],
      metadata: %{"retrieval_source" => "catalog"}
    },
    "search_products" => %{
      schema_version: "catalog_product_search_v1",
      handler_ref: "AgenticAssistantPlatformVe.LLM.ToolExecutor.search_products",
      tags: ["catalog", "rag"],
      metadata: %{"retrieval_source" => "catalog"}
    },
    "get_product_context" => %{
      schema_version: "catalog_product_context_v1",
      handler_ref: "AgenticAssistantPlatformVe.LLM.ToolExecutor.get_product_context",
      tags: ["catalog", "product_context"],
      metadata: %{"requires_prior_product" => true}
    },
    "get_live_facts" => %{
      schema_version: "catalog_live_facts_v1",
      handler_ref: "AgenticAssistantPlatformVe.LLM.ToolExecutor.get_live_facts",
      tags: ["catalog", "live_facts"],
      metadata: %{
        "external_dependency" => true,
        "requires_server_credentials" => true
      }
    }
  }

  def all do
    LLMTools.registered()
    |> Enum.flat_map(fn tool ->
      case Map.fetch(@metadata, tool.name) do
        {:ok, metadata} ->
          {:ok, definition} = build_definition(tool, metadata)
          [definition]

        :error ->
          []
      end
    end)
    |> Enum.sort_by(& &1.name)
  end

  def names, do: Enum.map(all(), & &1.name)

  def fetch(name) when is_binary(name) do
    case Enum.find(all(), &(&1.name == name)) do
      %ToolDefinition{} = definition -> {:ok, definition}
      nil -> {:error, :unknown_tool}
    end
  end

  def fetch(_name), do: {:error, :unknown_tool}

  def fetch!(name) do
    case fetch(name) do
      {:ok, definition} -> definition
      {:error, reason} -> raise ArgumentError, "unknown workflow tool #{inspect(name)}: #{reason}"
    end
  end

  defp build_definition(tool, metadata) do
    ToolDefinition.from_llm_tool(tool, %{
      schema_version: metadata.schema_version,
      source: @source,
      source_ref: @source_ref,
      side_effect_class: "read_only",
      approval_required: false,
      scope_kinds: ["tenant", "organization"],
      handler_ref: metadata.handler_ref,
      argument_policy: @argument_policy,
      result_projection: @result_projection,
      metadata: metadata.metadata,
      tags: metadata.tags
    })
  end
end
