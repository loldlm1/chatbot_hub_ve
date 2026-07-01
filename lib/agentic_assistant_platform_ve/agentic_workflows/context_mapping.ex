defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping do
  @moduledoc """
  Validates safe producer-to-consumer context mappings for compiled workflows.

  Mappings describe data flow only. They do not authorize tools, private data
  access, side effects, tenant scope, or organization scope.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator

  @types ~w(string integer number boolean null array object)
  @operation_outputs %{
    "execute_tools" => %{
      "safe_tool_metadata" => "object",
      "tools_evidence" => "object"
    },
    "assemble_context" => %{
      "safe_context_metadata" => "object"
    }
  }

  def validate_mappings(%{"nodes" => nodes, "context_mappings" => mappings}, schema_definitions)
      when is_list(nodes) and is_list(mappings) do
    node_index = Map.new(nodes, &{Map.get(&1, "id"), &1})
    schema_index = schema_index(schema_definitions)

    mappings
    |> Enum.flat_map(&validate_mapping(&1, node_index, schema_index))
    |> result()
  end

  def validate_mappings(%{"nodes" => nodes}, schema_definitions) when is_list(nodes),
    do: validate_mappings(%{"nodes" => nodes, "context_mappings" => []}, schema_definitions)

  def validate_mappings(_compiled_workflow, _schema_definitions),
    do: {:error, [issue("invalid_context_mapping", "#")]}

  defp validate_mapping(%{} = mapping, node_index, schema_index) do
    with :ok <- safe_mapping?(mapping),
         true <- is_binary(Map.get(mapping, "id")),
         from when is_binary(from) <- Map.get(mapping, "from"),
         to when is_binary(to) <- Map.get(mapping, "to"),
         true <- is_binary(Map.get(mapping, "input")),
         expected_type when expected_type in @types <- Map.get(mapping, "expected_type"),
         true <- is_boolean(Map.get(mapping, "required")),
         true <- is_binary(Map.get(mapping, "audit_projection")),
         %{} <- Map.get(node_index, to),
         {:ok, actual_type} <- producer_type(from, node_index, schema_index),
         :ok <- type_compatible?(actual_type, expected_type) do
      []
    else
      _error -> [issue("invalid_context_mapping", mapping_location(mapping))]
    end
  end

  defp validate_mapping(_mapping, _node_index, _schema_index),
    do: [issue("invalid_context_mapping", "#")]

  defp safe_mapping?(mapping) do
    if ArtifactSafety.safe?(mapping), do: :ok, else: {:error, :unsafe_mapping}
  end

  defp producer_type("workflow_state." <> field, _node_index, _schema_index) do
    case field do
      "planner_stage" -> {:ok, "string"}
      "allowed_next_actions" -> {:ok, "array"}
      "planner_attempts_used" -> {:ok, "integer"}
      "tool_rounds_used" -> {:ok, "integer"}
      "max_tool_rounds" -> {:ok, "integer"}
      "terminal_state" -> {:ok, "string"}
      _field -> {:error, :unknown_producer}
    end
  end

  defp producer_type(path, node_index, schema_index) do
    with [node_id, section | field_parts] when field_parts != [] <- String.split(path, "."),
         %{} = node <- Map.get(node_index, node_id) do
      node_producer_type(node, section, field_parts, schema_index)
    else
      _invalid -> {:error, :unknown_producer}
    end
  end

  defp node_producer_type(
         %{"agent_type" => "json", "schema_ref" => schema_ref},
         "output",
         field_parts,
         schema_index
       ) do
    with %SchemaDefinition{} = definition <- Map.get(schema_index, schema_ref),
         {:ok, field_schema} <- field_schema(definition.schema, field_parts),
         {:ok, type} <- schema_type(field_schema) do
      {:ok, type}
    else
      _error -> {:error, :unknown_producer}
    end
  end

  defp node_producer_type(%{"kind" => "operation"} = node, "output", [field], _schema_index) do
    operation_key = Map.get(node, "id") || Map.get(node, "operation_type")

    case get_in(@operation_outputs, [operation_key, field]) do
      type when is_binary(type) -> {:ok, type}
      _missing -> {:error, :unknown_producer}
    end
  end

  defp node_producer_type(_node, _section, _field_parts, _schema_index),
    do: {:error, :unknown_producer}

  defp field_schema(schema, field_parts) do
    Enum.reduce_while(field_parts, schema, fn field, current_schema ->
      case get_in(current_schema, ["properties", field]) do
        %{} = nested_schema -> {:cont, nested_schema}
        _missing -> {:halt, :error}
      end
    end)
    |> case do
      %{} = schema -> {:ok, schema}
      _error -> {:error, :unknown_field}
    end
  end

  defp schema_type(%{"type" => type}) when is_binary(type), do: {:ok, type}

  defp schema_type(%{"type" => types}) when is_list(types) do
    case Enum.find(types, &(&1 != "null")) do
      type when is_binary(type) -> {:ok, type}
      _missing -> {:ok, "null"}
    end
  end

  defp schema_type(%{"enum" => values}) when is_list(values) do
    cond do
      Enum.all?(values, &is_binary/1) -> {:ok, "string"}
      Enum.all?(values, &is_integer/1) -> {:ok, "integer"}
      Enum.all?(values, &is_number/1) -> {:ok, "number"}
      Enum.all?(values, &is_boolean/1) -> {:ok, "boolean"}
      true -> {:error, :unknown_type}
    end
  end

  defp schema_type(_schema), do: {:error, :unknown_type}

  defp type_compatible?(actual_type, expected_type) when actual_type == expected_type, do: :ok
  defp type_compatible?("integer", "number"), do: :ok
  defp type_compatible?(_actual_type, _expected_type), do: {:error, :type_mismatch}

  defp schema_index(schema_definitions) do
    schema_definitions
    |> List.wrap()
    |> Enum.flat_map(fn
      %SchemaDefinition{} = definition -> [{definition.name, definition}]
      _other -> []
    end)
    |> Map.new()
  end

  defp result([]), do: :ok
  defp result(issues), do: {:error, issues}

  defp issue(code, path), do: SchemaValidator.issue(code, path)

  defp mapping_location(%{"id" => id}) when is_binary(id), do: id
  defp mapping_location(%{"from" => from}) when is_binary(from), do: from
  defp mapping_location(_mapping), do: "#"
end
