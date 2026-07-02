defmodule AgenticAssistantPlatformVe.AgenticWorkflows.MemoryPolicy do
  @moduledoc """
  Normalizes graph-visible AgentMemory policy metadata.

  Phase 63 policy is descriptive only. It may declare safe read layers and the
  completed-safe-turn write path, but it must not authorize executable memory
  writes or store raw prompt/message/transcript content.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @modes ~w(none read_only read_write)
  @write_modes ~w(none completed_safe_turn_only metadata_only)
  @read_layers ~w(
    summary
    current_state
    peer_card
    commitments
    relevant_conclusions
    contradictions
    negative_findings
    stale_markers
    recent_transcript
    workflow_state
  )
  @phases ~w(planner tool_orchestrator final_answer)
  @authorities ~w(reference_only server_owned_state)
  @summary_types ~w(short current_state)
  @known_memory_keys ~w(
    mode
    read_layers
    write_mode
    write_executable
    context_assembler_ref
    query_plan_ref
  )
  @known_layer_keys ~w(name phases required max_items max_tokens authority)
  @known_recent_message_keys ~w(source window max_messages store_content)
  @known_compaction_keys ~w(mode summary_types required_when store_content)

  def normalize(agent_memory, recent_messages, compaction, opts \\ []) do
    path = Keyword.get(opts, :path, "#/context_policy")

    {memory, memory_issues} = normalize_agent_memory(agent_memory, "#{path}/agent_memory")

    {recent, recent_issues} =
      normalize_recent_messages(recent_messages, "#{path}/recent_messages")

    {compaction, compaction_issues} = normalize_compaction(compaction, "#{path}/compaction")

    issues = memory_issues ++ recent_issues ++ compaction_issues

    if issues == [] do
      {:ok,
       %{
         "agent_memory" => memory,
         "recent_messages" => recent,
         "compaction" => compaction
       }}
    else
      {:error, issues}
    end
  end

  def issue(code, path, attrs \\ %{}) do
    attrs
    |> Map.new()
    |> Map.put(:code, code)
    |> Map.put(:source, "workflow")
    |> Map.put(:path, path)
  end

  defp normalize_agent_memory(%{} = attrs, path) do
    attrs = stringify_keys(attrs)

    {layers, layer_issues} = normalize_layers(attrs["read_layers"], "#{path}/read_layers")

    memory =
      %{
        "mode" => attrs["mode"],
        "read_layers" => layers,
        "write_mode" => attrs["write_mode"],
        "write_executable" => attrs["write_executable"]
      }
      |> maybe_put("context_assembler_ref", attrs["context_assembler_ref"])
      |> maybe_put("query_plan_ref", attrs["query_plan_ref"])

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(
        unknown_key_issues(attrs, @known_memory_keys, path, "invalid_memory_read_policy")
      )
      |> maybe_issue(attrs["mode"] not in @modes, "invalid_memory_read_policy", "#{path}/mode")
      |> maybe_issue(
        attrs["write_mode"] not in @write_modes,
        "invalid_memory_read_policy",
        "#{path}/write_mode"
      )
      |> maybe_issue(
        attrs["write_executable"] != false,
        "memory_write_not_executable",
        "#{path}/write_executable"
      )
      |> maybe_issue(
        present?(attrs["context_assembler_ref"]) and
          not safe_ref?(attrs["context_assembler_ref"]),
        "invalid_memory_read_policy",
        "#{path}/context_assembler_ref"
      )
      |> maybe_issue(
        present?(attrs["query_plan_ref"]) and not safe_ref?(attrs["query_plan_ref"]),
        "invalid_memory_read_policy",
        "#{path}/query_plan_ref"
      )
      |> Kernel.++(layer_issues)

    {memory, issues}
  end

  defp normalize_agent_memory(_attrs, path),
    do: {%{}, [issue("invalid_memory_read_policy", path)]}

  defp normalize_layers(layers, path) when is_list(layers) and layers != [] do
    normalized =
      layers
      |> Enum.with_index()
      |> Enum.map(fn {layer, index} -> normalize_layer(layer, "#{path}/#{index}") end)

    layers =
      Enum.flat_map(normalized, fn
        {:ok, layer} -> [layer]
        {:error, _issues} -> []
      end)

    issues =
      normalized
      |> Enum.flat_map(fn
        {:ok, _layer} -> []
        {:error, issues} -> issues
      end)
      |> Kernel.++(duplicate_layer_issues(layers, path))

    {layers, issues}
  end

  defp normalize_layers(_layers, path), do: {[], [issue("invalid_memory_read_policy", path)]}

  defp normalize_layer(%{} = attrs, path) do
    attrs = stringify_keys(attrs)
    name = attrs["name"]
    phases = normalize_string_list(attrs["phases"])
    required = if is_boolean(attrs["required"]), do: attrs["required"], else: false
    authority = attrs["authority"] || default_authority(name)

    layer =
      %{
        "name" => name,
        "phases" => phases,
        "required" => required,
        "authority" => authority
      }
      |> maybe_put("max_items", attrs["max_items"])
      |> maybe_put("max_tokens", attrs["max_tokens"])

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(
        unknown_key_issues(attrs, @known_layer_keys, path, "invalid_memory_read_policy")
      )
      |> maybe_issue(name not in @read_layers, "invalid_memory_read_policy", "#{path}/name")
      |> maybe_issue(phases == [], "invalid_memory_read_policy", "#{path}/phases")
      |> maybe_issue(
        Enum.any?(phases, &(&1 not in @phases)),
        "invalid_memory_read_policy",
        "#{path}/phases"
      )
      |> maybe_issue(
        not is_nil(attrs["required"]) and not is_boolean(attrs["required"]),
        "invalid_memory_read_policy",
        "#{path}/required"
      )
      |> maybe_issue(
        not bounded_integer?(attrs["max_items"], 0, 80),
        "invalid_memory_read_policy",
        "#{path}/max_items"
      )
      |> maybe_issue(
        not bounded_integer?(attrs["max_tokens"], 0, 12_000),
        "invalid_memory_read_policy",
        "#{path}/max_tokens"
      )
      |> maybe_issue(
        authority not in @authorities,
        "invalid_memory_read_policy",
        "#{path}/authority"
      )
      |> maybe_issue(
        name == "workflow_state" and authority != "server_owned_state",
        "invalid_memory_read_policy",
        "#{path}/authority"
      )
      |> maybe_issue(
        name != "workflow_state" and authority == "server_owned_state",
        "invalid_memory_read_policy",
        "#{path}/authority"
      )

    if issues == [], do: {:ok, layer}, else: {:error, issues}
  end

  defp normalize_layer(_attrs, path), do: {:error, [issue("invalid_memory_read_policy", path)]}

  defp normalize_recent_messages(%{} = attrs, path) do
    attrs = stringify_keys(attrs)

    recent =
      %{
        "source" => attrs["source"],
        "window" => attrs["window"],
        "store_content" => attrs["store_content"] || false
      }
      |> maybe_put("max_messages", attrs["max_messages"])

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(
        unknown_key_issues(
          attrs,
          @known_recent_message_keys,
          path,
          "invalid_recent_messages_policy"
        )
      )
      |> maybe_issue(
        attrs["source"] != "redacted_recent_messages",
        "invalid_recent_messages_policy",
        "#{path}/source"
      )
      |> maybe_issue(
        not safe_ref?(attrs["window"]),
        "invalid_recent_messages_policy",
        "#{path}/window"
      )
      |> maybe_issue(
        not bounded_integer?(attrs["max_messages"], 0, 24),
        "invalid_recent_messages_policy",
        "#{path}/max_messages"
      )
      |> maybe_issue(
        not is_nil(attrs["store_content"]) and attrs["store_content"] != false,
        "invalid_recent_messages_policy",
        "#{path}/store_content"
      )

    {recent, issues}
  end

  defp normalize_recent_messages(_attrs, path),
    do: {%{}, [issue("invalid_recent_messages_policy", path)]}

  defp normalize_compaction(%{} = attrs, path) do
    attrs = stringify_keys(attrs)
    summary_types = normalize_string_list(attrs["summary_types"])

    compaction =
      %{
        "mode" => attrs["mode"],
        "summary_types" => summary_types,
        "store_content" => attrs["store_content"] || false
      }
      |> maybe_put("required_when", attrs["required_when"])

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(
        unknown_key_issues(attrs, @known_compaction_keys, path, "invalid_compaction_policy")
      )
      |> maybe_issue(
        attrs["mode"] not in ~w(disabled session_summaries),
        "invalid_compaction_policy",
        "#{path}/mode"
      )
      |> maybe_issue(
        attrs["mode"] == "session_summaries" and summary_types == [],
        "invalid_compaction_policy",
        "#{path}/summary_types"
      )
      |> maybe_issue(
        Enum.any?(summary_types, &(&1 not in @summary_types)),
        "invalid_compaction_policy",
        "#{path}/summary_types"
      )
      |> maybe_issue(
        not is_nil(attrs["required_when"]) and not safe_ref?(attrs["required_when"]),
        "invalid_compaction_policy",
        "#{path}/required_when"
      )
      |> maybe_issue(
        not is_nil(attrs["store_content"]) and attrs["store_content"] != false,
        "invalid_compaction_policy",
        "#{path}/store_content"
      )

    {compaction, issues}
  end

  defp normalize_compaction(_attrs, path), do: {%{}, [issue("invalid_compaction_policy", path)]}

  defp duplicate_layer_issues(layers, path) do
    layers
    |> Enum.map(& &1["name"])
    |> Enum.frequencies()
    |> Enum.flat_map(fn
      {_name, 1} -> []
      {name, _count} -> [issue("invalid_memory_read_policy", path, policy_ref: name)]
    end)
  end

  defp unsafe_issues(issues, attrs, path) do
    case ArtifactSafety.unsafe_path(attrs) do
      nil -> issues
      unsafe_path -> issues ++ [issue("unsafe_context_policy", json_pointer(path, unsafe_path))]
    end
  end

  defp unknown_key_issues(attrs, allowed_keys, path, code) do
    attrs
    |> Map.keys()
    |> Enum.reject(&(&1 in allowed_keys))
    |> Enum.map(&issue(code, "#{path}/#{escape_pointer(&1)}"))
  end

  defp maybe_issue(issues, true, code, path), do: issues ++ [issue(code, path)]
  defp maybe_issue(issues, false, _code, _path), do: issues

  defp bounded_integer?(nil, _min, _max), do: true
  defp bounded_integer?(value, min, max) when is_integer(value), do: value >= min and value <= max
  defp bounded_integer?(_value, _min, _max), do: false

  defp safe_ref?(value) when is_binary(value) do
    value = String.trim(value)
    value != "" and String.length(value) <= 200 and ArtifactSafety.safe?(value)
  end

  defp safe_ref?(_value), do: false

  defp normalize_string_list(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp normalize_string_list(_values), do: []

  defp default_authority("workflow_state"), do: "server_owned_state"
  defp default_authority(_name), do: "reference_only"

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp stringify_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp json_pointer(base, []), do: base

  defp json_pointer(base, path) do
    Enum.reduce(path, base, fn part, acc -> acc <> "/" <> escape_pointer(part) end)
  end

  defp escape_pointer(value) do
    value
    |> to_string()
    |> String.replace("~", "~0")
    |> String.replace("/", "~1")
  end
end
