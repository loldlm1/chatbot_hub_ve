defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.RegistryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Registry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition

  test "lists current catalog tools as safe app-managed definitions" do
    definitions = Registry.all()

    assert Enum.map(definitions, & &1.name) == [
             "get_live_facts",
             "get_product_context",
             "search_catalog",
             "search_products"
           ]

    assert Enum.all?(definitions, fn %ToolDefinition{} = definition ->
             definition.side_effect_class == "read_only" and
               definition.approval_required == false and
               definition.source_ref == "AgenticAssistantPlatformVe.LLM.Tools" and
               definition.argument_policy == "validate_before_execution" and
               definition.result_projection == "safe_tool_metadata" and
               definition.schema_hash =~ ~r/^[a-f0-9]{64}$/ and
               definition.schema_version != "current" and
               ArtifactSafety.safe?(ToolDefinition.safe_projection(definition))
           end)
  end

  test "records live facts as read-only with safe external dependency metadata" do
    assert {:ok, definition} = Registry.fetch("get_live_facts")

    assert definition.side_effect_class == "read_only"
    assert definition.metadata["external_dependency"] == true
    assert definition.metadata["requires_server_credentials"] == true
    refute inspect(ToolDefinition.safe_projection(definition)) =~ "credential="
  end

  test "returns deterministic refs and rejects unknown tools" do
    assert {:ok, definition} = Registry.fetch("search_catalog")

    assert ToolDefinition.to_ref(definition) == %{
             "name" => "search_catalog",
             "schema_version" => "storefront_catalog_search_v1",
             "schema_hash" => definition.schema_hash,
             "source" => "AgenticAssistantPlatformVe.LLM.Tools"
           }

    assert {:error, :unknown_tool} = Registry.fetch("checkout")
  end
end
