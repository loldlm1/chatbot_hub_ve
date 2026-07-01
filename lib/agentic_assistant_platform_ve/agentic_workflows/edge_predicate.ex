defmodule AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate do
  @moduledoc """
  Normalizes and validates compiled workflow edge predicates.

  The validator is deliberately constrained to structured condition objects.
  It does not evaluate predicates or execute workflow nodes.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator

  @comparison_ops ~w(eq neq in not_in gt gte lt lte exists)
  @numeric_ops ~w(gt gte lt lte)
  @set_ops ~w(in not_in)
  @workflow_state_fields MapSet.new(~w(
    allowed_next_actions
    max_tool_rounds
    planner_attempts_remaining
    planner_attempts_used
    planner_stage
    terminal_decision_required
    terminal_state
    tool_rounds_remaining
    tool_rounds_used
  ))
  @validation_field_schemas %{
    "simple_answer_safe" => %{"type" => "boolean"},
    "status" => %{"type" => "string", "enum" => ~w(strict_json_valid schema_failure_exhausted)}
  }
  @tool_call_statuses ~w(valid invalid)

  def normalize(%{"all" => conditions}) when is_list(conditions) and conditions != [] do
    normalize_group(:all, conditions)
  end

  def normalize(%{"any" => conditions}) when is_list(conditions) and conditions != [] do
    normalize_group(:any, conditions)
  end

  def normalize(%{"path" => path, "op" => op} = predicate)
      when is_binary(path) and op in @comparison_ops do
    {:ok,
     %{
       kind: :predicate,
       path: path,
       op: op,
       value: Map.get(predicate, "value")
     }}
  end

  def normalize(_condition), do: {:error, [issue("invalid_edge_predicate", "#")]}

  def validate_edges(%{"nodes" => nodes, "edges" => edges}, schema_definitions)
      when is_list(nodes) and is_list(edges) do
    node_index = Map.new(nodes, &{Map.get(&1, "id"), &1})
    schema_index = schema_index(schema_definitions)

    edges
    |> Enum.flat_map(&validate_edge(&1, node_index, schema_index))
    |> result()
  end

  def validate_edges(_compiled_workflow, _schema_definitions),
    do: {:error, [issue("invalid_edge_predicate", "#")]}

  def validate_condition(condition, nodes, schema_definitions) do
    node_index = Map.new(nodes, &{Map.get(&1, "id"), &1})
    schema_index = schema_index(schema_definitions)

    condition
    |> validate_condition(node_index, schema_index, "#")
    |> result()
  end

  defp normalize_group(kind, conditions) do
    conditions
    |> Enum.reduce_while({:ok, []}, fn condition, {:ok, normalized} ->
      case normalize(condition) do
        {:ok, condition} -> {:cont, {:ok, [condition | normalized]}}
        {:error, issues} -> {:halt, {:error, issues}}
      end
    end)
    |> case do
      {:ok, conditions} -> {:ok, %{kind: kind, conditions: Enum.reverse(conditions)}}
      {:error, issues} -> {:error, issues}
    end
  end

  defp validate_edge(%{"condition" => condition, "id" => edge_id}, node_index, schema_index) do
    validate_condition(condition, node_index, schema_index, edge_id)
  end

  defp validate_edge(_edge, _node_index, _schema_index), do: []

  defp validate_condition(%{"all" => conditions}, node_index, schema_index, edge_id)
       when is_list(conditions) and conditions != [] do
    Enum.flat_map(conditions, &validate_condition(&1, node_index, schema_index, edge_id))
  end

  defp validate_condition(%{"any" => conditions}, node_index, schema_index, edge_id)
       when is_list(conditions) and conditions != [] do
    Enum.flat_map(conditions, &validate_condition(&1, node_index, schema_index, edge_id))
  end

  defp validate_condition(
         %{"path" => path, "op" => op} = predicate,
         node_index,
         schema_index,
         edge_id
       )
       when is_binary(path) do
    if op in @comparison_ops do
      validate_predicate(predicate, node_index, schema_index, edge_id)
    else
      [issue("invalid_predicate_operator", path, edge_id)]
    end
  end

  defp validate_condition(_condition, _node_index, _schema_index, edge_id) do
    [issue("invalid_edge_predicate", "#", edge_id)]
  end

  defp validate_predicate(
         %{"path" => "workflow_state." <> field, "op" => op} = predicate,
         _nodes,
         _schemas,
         edge_id
       ) do
    if MapSet.member?(@workflow_state_fields, field) do
      validate_operator_and_value(
        :workflow_state,
        %{},
        op,
        Map.get(predicate, "value"),
        field,
        edge_id
      )
    else
      [issue("unknown_predicate_path", "workflow_state." <> field, edge_id)]
    end
  end

  defp validate_predicate(
         %{"path" => path, "op" => op} = predicate,
         node_index,
         schema_index,
         edge_id
       ) do
    with [node_id, section | field_parts] when field_parts != [] <- String.split(path, "."),
         %{} = node <- Map.get(node_index, node_id) do
      validate_node_predicate(
        node,
        section,
        field_parts,
        op,
        Map.get(predicate, "value"),
        path,
        schema_index,
        edge_id
      )
    else
      _invalid -> [issue("unknown_predicate_path", path, edge_id)]
    end
  end

  defp validate_node_predicate(
         %{"agent_type" => "json", "schema_ref" => schema_ref},
         "output",
         field_parts,
         op,
         value,
         path,
         schema_index,
         edge_id
       ) do
    with %SchemaDefinition{} = definition <- Map.get(schema_index, schema_ref),
         :ok <- ensure_routeable_field(definition, field_parts, path, edge_id),
         {:ok, field_schema} <- field_schema(definition.schema, field_parts) do
      validate_operator_and_value(:schema_field, field_schema, op, value, path, edge_id)
    else
      nil -> [issue("schema_ref_not_found", schema_ref, edge_id)]
      {:error, issue} -> [issue]
    end
  end

  defp validate_node_predicate(
         %{"agent_type" => "json"},
         "validation",
         [field],
         op,
         value,
         path,
         _schema_index,
         edge_id
       ) do
    case Map.fetch(@validation_field_schemas, field) do
      {:ok, field_schema} ->
        validate_operator_and_value(:validation_field, field_schema, op, value, path, edge_id)

      :error ->
        [issue("unknown_predicate_path", path, edge_id)]
    end
  end

  defp validate_node_predicate(
         %{"agent_type" => "tools"},
         "tool_calls",
         ["status"],
         op,
         value,
         path,
         _schema_index,
         edge_id
       ) do
    field_schema = %{"type" => "string", "enum" => @tool_call_statuses}
    validate_operator_and_value(:schema_field, field_schema, op, value, path, edge_id)
  end

  defp validate_node_predicate(
         _node,
         _section,
         _field_parts,
         _op,
         _value,
         path,
         _schemas,
         edge_id
       ) do
    [issue("unknown_predicate_path", path, edge_id)]
  end

  defp ensure_routeable_field(
         %SchemaDefinition{routeable_fields: []},
         _field_parts,
         _path,
         _edge_id
       ),
       do: :ok

  defp ensure_routeable_field(%SchemaDefinition{} = definition, field_parts, path, edge_id) do
    field = Enum.join(field_parts, ".")

    if field in definition.routeable_fields do
      :ok
    else
      {:error, issue("unknown_predicate_path", path, edge_id)}
    end
  end

  defp field_schema(schema, field_parts) do
    Enum.reduce_while(field_parts, schema, fn field, current_schema ->
      case get_in(current_schema, ["properties", field]) do
        %{} = nested_schema -> {:cont, nested_schema}
        _missing -> {:halt, {:error, issue("unknown_predicate_path", field)}}
      end
    end)
    |> case do
      {:error, issue} -> {:error, issue}
      %{} = schema -> {:ok, schema}
      _invalid -> {:error, issue("unknown_predicate_path", Enum.join(field_parts, "."))}
    end
  end

  defp validate_operator_and_value(_kind, _field_schema, "exists", _value, _path, _edge_id),
    do: []

  defp validate_operator_and_value(:workflow_state, _field_schema, op, value, path, edge_id) do
    cond do
      op in @set_ops and not is_list(value) ->
        [issue("invalid_predicate_value", path, edge_id)]

      op in @numeric_ops and not is_number(value) ->
        [issue("invalid_predicate_value", path, edge_id)]

      true ->
        []
    end
  end

  defp validate_operator_and_value(_kind, field_schema, op, value, path, edge_id) do
    cond do
      op in @numeric_ops and not numeric_field?(field_schema) ->
        [issue("invalid_predicate_operator", path, edge_id)]

      op in @numeric_ops and not is_number(value) ->
        [issue("invalid_predicate_value", path, edge_id)]

      op in @set_ops and not is_list(value) ->
        [issue("invalid_predicate_value", path, edge_id)]

      op in @set_ops ->
        Enum.flat_map(value, &validate_schema_value(field_schema, &1, path, edge_id))

      op in ["eq", "neq"] ->
        validate_schema_value(field_schema, value, path, edge_id)

      true ->
        []
    end
  end

  defp validate_schema_value(%{"enum" => allowed_values}, value, path, edge_id) do
    if value in allowed_values do
      []
    else
      [issue("invalid_predicate_value", path, edge_id)]
    end
  end

  defp validate_schema_value(%{"const" => allowed_value}, value, path, edge_id) do
    if value == allowed_value do
      []
    else
      [issue("invalid_predicate_value", path, edge_id)]
    end
  end

  defp validate_schema_value(%{"type" => type}, value, path, edge_id) do
    if type_matches?(type, value) do
      []
    else
      [issue("invalid_predicate_value", path, edge_id)]
    end
  end

  defp validate_schema_value(_field_schema, _value, _path, _edge_id), do: []

  defp numeric_field?(%{"type" => type}),
    do: type in ["integer", "number"] or numeric_union?(type)

  defp numeric_field?(_field_schema), do: false

  defp numeric_union?(types) when is_list(types),
    do: Enum.any?(types, &(&1 in ["integer", "number"]))

  defp numeric_union?(_types), do: false

  defp type_matches?(types, value) when is_list(types),
    do: Enum.any?(types, &type_matches?(&1, value))

  defp type_matches?("string", value), do: is_binary(value)
  defp type_matches?("integer", value), do: is_integer(value)
  defp type_matches?("number", value), do: is_number(value)
  defp type_matches?("boolean", value), do: is_boolean(value)
  defp type_matches?("null", value), do: is_nil(value)
  defp type_matches?("array", value), do: is_list(value)
  defp type_matches?("object", value), do: is_map(value)
  defp type_matches?(_type, _value), do: true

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

  defp issue(code, path, edge_id \\ nil) do
    SchemaValidator.issue(code, path)
    |> maybe_put_edge_id(edge_id)
  end

  defp maybe_put_edge_id(issue, nil), do: issue
  defp maybe_put_edge_id(issue, "#"), do: issue
  defp maybe_put_edge_id(issue, edge_id), do: Map.put(issue, :edge_id, edge_id)
end
