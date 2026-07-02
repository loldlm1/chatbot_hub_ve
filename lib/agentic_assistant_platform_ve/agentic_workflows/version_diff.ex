defmodule AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiff do
  @moduledoc """
  Compares workflow versions through safe workflow-builder projections.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @max_text 300
  @redacted "[redacted unsafe value]"

  def compare_versions(%WorkflowVersion{} = base, %WorkflowVersion{} = compare) do
    with :ok <- ensure_same_workflow(base, compare) do
      base_projection = WorkflowProjection.from_version(base)
      compare_projection = WorkflowProjection.from_version(compare)

      groups = [
        map_group(
          "version_metadata",
          "Version metadata",
          base_metadata(base_projection),
          compare_metadata(compare_projection),
          true
        ),
        map_group(
          "source_bundle",
          "Source bundle hashes",
          base_projection.source_manifest,
          compare_projection.source_manifest,
          true
        ),
        map_group(
          "compiler",
          "Compiler metadata",
          base_projection.compiler,
          compare_projection.compiler,
          false
        ),
        list_group(
          "nodes",
          "Graph nodes",
          base_projection.nodes,
          compare_projection.nodes,
          :id,
          true
        ),
        list_group(
          "edges",
          "Graph edges",
          base_projection.edges,
          compare_projection.edges,
          :id,
          true
        ),
        list_group(
          "agents",
          "Agent bindings",
          base_projection.agents,
          compare_projection.agents,
          :id,
          true
        ),
        list_group(
          "operations",
          "Operations",
          base_projection.operations,
          compare_projection.operations,
          :id,
          true
        ),
        list_group(
          "schemas",
          "Schemas",
          base_projection.schemas,
          compare_projection.schemas,
          &schema_key/1,
          true
        ),
        list_group(
          "prompts",
          "Prompt refs",
          base_projection.prompts,
          compare_projection.prompts,
          &prompt_key/1,
          true
        ),
        list_group(
          "tool_grants",
          "Tool grants",
          base_projection.tool_grants,
          compare_projection.tool_grants,
          :id,
          true
        ),
        map_group(
          "policies",
          "Policies and limits",
          base_projection.policies,
          compare_projection.policies,
          true
        ),
        list_group(
          "validation",
          "Validation issues",
          base_projection.validation_issues,
          compare_projection.validation_issues,
          &issue_key/1,
          false
        )
      ]

      {:ok,
       %{
         base_version: version_ref(base_projection),
         compare_version: version_ref(compare_projection),
         summary: summary(base, compare, groups),
         groups: groups
       }}
    end
  end

  def compare_versions(_base, _compare), do: {:error, :invalid_version}

  defp ensure_same_workflow(%WorkflowVersion{agentic_workflow_id: workflow_id}, %WorkflowVersion{
         agentic_workflow_id: workflow_id
       })
       when is_integer(workflow_id),
       do: :ok

  defp ensure_same_workflow(_base, _compare), do: {:error, :workflow_mismatch}

  defp base_metadata(projection) do
    %{
      "version_number" => projection.version_number,
      "version_label" => projection.version_label,
      "validation_status" => projection.validation_status,
      "hash_status" => projection.hash_status,
      "workflow_key" => projection.workflow_key
    }
  end

  defp compare_metadata(projection), do: base_metadata(projection)

  defp version_ref(projection) do
    %{
      public_id: projection.version_public_id,
      number: projection.version_number,
      label: projection.version_label,
      validation_status: projection.validation_status,
      hash_status: projection.hash_status
    }
  end

  defp summary(base, compare, groups) do
    added_count = Enum.reduce(groups, 0, &(&2 + length(&1.added)))
    removed_count = Enum.reduce(groups, 0, &(&2 + length(&1.removed)))
    changed_count = Enum.reduce(groups, 0, &(&2 + length(&1.changed)))
    unchanged_count = Enum.reduce(groups, 0, &(&2 + &1.unchanged_count))

    activation_relevant_count =
      groups
      |> Enum.filter(& &1.activation_relevant?)
      |> Enum.reduce(0, fn group, count ->
        count + length(group.added) + length(group.removed) + length(group.changed)
      end)

    %{
      same_version?: same_version?(base, compare),
      added_count: added_count,
      removed_count: removed_count,
      changed_count: changed_count,
      unchanged_count: unchanged_count,
      activation_relevant_count: activation_relevant_count
    }
  end

  defp same_version?(%WorkflowVersion{id: id}, %WorkflowVersion{id: id}) when is_integer(id),
    do: true

  defp same_version?(%WorkflowVersion{public_id: public_id}, %WorkflowVersion{
         public_id: public_id
       })
       when is_binary(public_id),
       do: true

  defp same_version?(_base, _compare), do: false

  defp map_group(key, label, base_map, compare_map, activation_relevant?) do
    base_map = normalize_map(base_map)
    compare_map = normalize_map(compare_map)

    all_keys =
      (Map.keys(base_map) ++ Map.keys(compare_map))
      |> Enum.uniq()
      |> Enum.sort_by(&to_string/1)

    {added, removed, changed, unchanged_count} =
      Enum.reduce(all_keys, {[], [], [], 0}, fn key, {added, removed, changed, unchanged_count} ->
        base_has? = Map.has_key?(base_map, key)
        compare_has? = Map.has_key?(compare_map, key)
        base_value = Map.get(base_map, key)
        compare_value = Map.get(compare_map, key)

        cond do
          not base_has? and compare_has? ->
            {[entry(key, compare_value) | added], removed, changed, unchanged_count}

          base_has? and not compare_has? ->
            {added, [entry(key, base_value) | removed], changed, unchanged_count}

          equivalent?(base_value, compare_value) ->
            {added, removed, changed, unchanged_count + 1}

          true ->
            {added, removed, [changed_entry(key, base_value, compare_value) | changed],
             unchanged_count}
        end
      end)

    group(key, label, added, removed, changed, unchanged_count, activation_relevant?)
  end

  defp list_group(key, label, base_values, compare_values, key_fun, activation_relevant?) do
    base_by_key = keyed_map(base_values, key_fun)
    compare_by_key = keyed_map(compare_values, key_fun)

    all_keys =
      (Map.keys(base_by_key) ++ Map.keys(compare_by_key))
      |> Enum.uniq()
      |> Enum.sort()

    {added, removed, changed, unchanged_count} =
      Enum.reduce(all_keys, {[], [], [], 0}, fn item_key,
                                                {added, removed, changed, unchanged_count} ->
        base_item = Map.get(base_by_key, item_key)
        compare_item = Map.get(compare_by_key, item_key)

        cond do
          is_nil(base_item) and not is_nil(compare_item) ->
            {[entry(item_key, compare_item) | added], removed, changed, unchanged_count}

          not is_nil(base_item) and is_nil(compare_item) ->
            {added, [entry(item_key, base_item) | removed], changed, unchanged_count}

          equivalent?(base_item, compare_item) ->
            {added, removed, changed, unchanged_count + 1}

          true ->
            {added, removed, [changed_entry(item_key, base_item, compare_item) | changed],
             unchanged_count}
        end
      end)

    group(key, label, added, removed, changed, unchanged_count, activation_relevant?)
  end

  defp group(key, label, added, removed, changed, unchanged_count, activation_relevant?) do
    %{
      key: key,
      label: label,
      activation_relevant?: activation_relevant?,
      added: Enum.reverse(added),
      removed: Enum.reverse(removed),
      changed: Enum.reverse(changed),
      unchanged_count: unchanged_count
    }
  end

  defp keyed_map(values, key_fun) when is_list(values) do
    values
    |> Enum.map(fn value -> {entry_key(value, key_fun), normalize_map(value)} end)
    |> Enum.reject(fn {key, _value} -> key in [nil, ""] end)
    |> Map.new()
  end

  defp keyed_map(_values, _key_fun), do: %{}

  defp entry_key(value, key) when is_atom(key), do: safe_text(Map.get(value, key))
  defp entry_key(value, key_fun) when is_function(key_fun, 1), do: safe_text(key_fun.(value))

  defp schema_key(schema), do: [schema.name, schema.version] |> Enum.join(":")
  defp prompt_key(prompt), do: [prompt.agent, prompt.name, prompt.version] |> Enum.join(":")
  defp issue_key(issue), do: [issue.severity, issue.code, issue.path] |> Enum.join(":")

  defp entry(key, value) do
    %{
      key: safe_text(key),
      label: safe_label(value, key),
      value: safe_value(value)
    }
  end

  defp changed_entry(key, base_value, compare_value) do
    fields =
      case changed_fields(base_value, compare_value) do
        [] -> [safe_text(key)]
        fields -> fields
      end

    %{
      key: safe_text(key),
      label: safe_label(compare_value, key),
      fields: fields,
      before: safe_value(base_value),
      after: safe_value(compare_value)
    }
  end

  defp changed_fields(base_value, compare_value) do
    base_map = normalize_map(base_value)
    compare_map = normalize_map(compare_value)

    (Map.keys(base_map) ++ Map.keys(compare_map))
    |> Enum.uniq()
    |> Enum.reject(&equivalent?(Map.get(base_map, &1), Map.get(compare_map, &1)))
    |> Enum.sort_by(&to_string/1)
    |> Enum.map(&safe_text/1)
  end

  defp safe_label(value, fallback) do
    value = normalize_map(value)

    value[:name] ||
      value["name"] ||
      value[:label] ||
      value["label"] ||
      value[:id] ||
      value["id"] ||
      fallback
      |> safe_text()
  end

  defp normalize_map(%{} = value), do: Map.new(value)
  defp normalize_map(_value), do: %{}

  defp equivalent?(left, right), do: normalize_for_compare(left) == normalize_for_compare(right)

  defp normalize_for_compare(%{} = value) do
    value
    |> Map.new(fn {key, nested} -> {to_string(key), normalize_for_compare(nested)} end)
    |> Enum.sort_by(fn {key, _value} -> key end)
  end

  defp normalize_for_compare(value) when is_list(value),
    do: Enum.map(value, &normalize_for_compare/1)

  defp normalize_for_compare(value), do: value

  defp safe_value(value) do
    value
    |> inspect(limit: 20, printable_limit: @max_text)
    |> safe_text()
  end

  defp safe_text(nil), do: nil

  defp safe_text(value) when is_binary(value) do
    if ArtifactSafety.safe?(value) do
      value
      |> String.replace(~r/[\r\n\t]+/, " ")
      |> String.slice(0, @max_text)
    else
      @redacted
    end
  end

  defp safe_text(value) when is_atom(value), do: value |> Atom.to_string() |> safe_text()
  defp safe_text(value) when is_integer(value), do: Integer.to_string(value)
  defp safe_text(value) when is_boolean(value), do: to_string(value)

  defp safe_text(value),
    do: value |> inspect(limit: 10, printable_limit: @max_text) |> safe_text()
end
