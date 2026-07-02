defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition do
  @moduledoc """
  Safe registry metadata for one backend-owned workflow tool.

  This struct is authorization metadata only. It must not contain raw tool
  arguments, tool results, credentials, tokens, authorization headers, provider
  payloads, prompts, customer messages, or hidden reasoning.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.LLM.Tool

  @enforce_keys [
    :name,
    :description,
    :parameters,
    :schema_version,
    :schema_hash,
    :source,
    :source_ref,
    :side_effect_class,
    :approval_required,
    :scope_kinds,
    :handler_ref,
    :argument_policy,
    :result_projection
  ]
  defstruct [
    :name,
    :description,
    :parameters,
    :schema_version,
    :schema_hash,
    :source,
    :source_ref,
    :side_effect_class,
    :approval_required,
    :scope_kinds,
    :handler_ref,
    :argument_policy,
    :result_projection,
    metadata: %{},
    tags: []
  ]

  def from_llm_tool(%Tool{} = tool, attrs) when is_map(attrs) do
    attrs = stringify_keys(attrs)
    parameters = tool.parameters

    definition = %__MODULE__{
      name: tool.name,
      description: tool.description,
      parameters: parameters,
      schema_version: string!(attrs["schema_version"], "schema_version"),
      schema_hash: SchemaDefinition.hash_schema(parameters),
      source: string!(attrs["source"], "source"),
      source_ref: string!(attrs["source_ref"], "source_ref"),
      side_effect_class: string!(attrs["side_effect_class"], "side_effect_class"),
      approval_required: boolean!(attrs["approval_required"], "approval_required"),
      scope_kinds: string_list!(attrs["scope_kinds"], "scope_kinds"),
      handler_ref: string!(attrs["handler_ref"], "handler_ref"),
      argument_policy: string!(attrs["argument_policy"], "argument_policy"),
      result_projection: string!(attrs["result_projection"], "result_projection"),
      metadata: safe_map(attrs["metadata"] || %{}),
      tags: string_list(attrs["tags"] || [])
    }

    if ArtifactSafety.safe?(safe_projection(definition)) do
      {:ok, definition}
    else
      {:error, :unsafe_tool_definition}
    end
  rescue
    ArgumentError -> {:error, :invalid_tool_definition}
  end

  def to_ref(%__MODULE__{} = definition) do
    %{
      "name" => definition.name,
      "schema_version" => definition.schema_version,
      "schema_hash" => definition.schema_hash,
      "source" => definition.source_ref
    }
  end

  def safe_projection(%__MODULE__{} = definition) do
    %{
      "name" => definition.name,
      "schema_version" => definition.schema_version,
      "schema_hash" => definition.schema_hash,
      "source" => definition.source,
      "source_ref" => definition.source_ref,
      "side_effect_class" => definition.side_effect_class,
      "approval_required" => definition.approval_required,
      "scope_kinds" => definition.scope_kinds,
      "handler_ref" => definition.handler_ref,
      "argument_policy" => definition.argument_policy,
      "result_projection" => definition.result_projection,
      "metadata" => definition.metadata,
      "tags" => definition.tags
    }
  end

  defp stringify_keys(map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp string!(value, field) when is_binary(value) do
    value = String.trim(value)
    if value == "", do: raise(ArgumentError, field), else: value
  end

  defp string!(_value, field), do: raise(ArgumentError, field)

  defp boolean!(value, _field) when is_boolean(value), do: value
  defp boolean!(_value, field), do: raise(ArgumentError, field)

  defp string_list!(value, field) do
    case string_list(value) do
      [] -> raise(ArgumentError, field)
      values -> values
    end
  end

  defp string_list(value) when is_list(value) do
    Enum.flat_map(value, fn
      item when is_binary(item) ->
        item = String.trim(item)
        if item == "", do: [], else: [item]

      _item ->
        []
    end)
  end

  defp string_list(_value), do: []

  defp safe_map(%{} = map), do: stringify_keys(map)
  defp safe_map(_map), do: %{}
end
