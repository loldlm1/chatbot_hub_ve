defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ManifestProjectionPolicy do
  @moduledoc """
  Normalizes safe manifest and workflow-state projection policy metadata.

  Projection policy is an allowlist for admin/runtime metadata. It must never
  include prompt bodies, raw messages, raw transcripts, provider/tool payloads,
  credentials, tokens, authorization headers, or hidden reasoning.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @manifest_include ~w(
    layer_names
    prompt_layer_ids
    content_hashes
    token_estimates
    source_ranges
    omission_reasons
    query_hashes
    retrieval_trace_public_id
    retrieval_mode
    top_k
    result_count
    live_facts_status
    policy_refs
  )
  @manifest_exclude ~w(
    prompt_bodies
    message_content
    transcript_content
    provider_payloads
    tool_arguments
    tool_results
    credentials
    tokens
    token_digests
    authorization_headers
    hidden_reasoning
  )
  @workflow_state_include ~w(
    planner_stage
    allowed_next_actions
    llm_attempts_used
    planner_attempts_used
    tool_rounds_used
    loop_limits
    terminal_status
    selected_edge_ids
    selected_node_ids
    safe_blocked_reasons
  )
  @known_manifest_keys ~w(id include exclude)
  @known_workflow_state_keys ~w(id include)

  def normalize(manifest_projection, workflow_state_projection, opts \\ []) do
    path = Keyword.get(opts, :path, "#/context_policy")

    {manifest, manifest_issues} =
      normalize_manifest_projection(manifest_projection, "#{path}/manifest_projection")

    {workflow_state, workflow_state_issues} =
      normalize_workflow_state_projection(
        workflow_state_projection,
        "#{path}/workflow_state_projection"
      )

    issues = manifest_issues ++ workflow_state_issues

    if issues == [] do
      {:ok,
       %{
         "manifest_projection" => manifest,
         "workflow_state_projection" => workflow_state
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

  defp normalize_manifest_projection(%{} = attrs, path) do
    attrs = stringify_keys(attrs)
    include = normalize_string_list(attrs["include"])
    exclude = normalize_string_list(attrs["exclude"])

    manifest = %{
      "id" => attrs["id"],
      "include" => include,
      "exclude" => exclude
    }

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(unknown_key_issues(attrs, @known_manifest_keys, path))
      |> maybe_issue(
        not context_projection_id?(attrs["id"]),
        "unsafe_manifest_projection",
        "#{path}/id"
      )
      |> maybe_issue(include == [], "unsafe_manifest_projection", "#{path}/include")
      |> maybe_issue(exclude == [], "unsafe_manifest_projection", "#{path}/exclude")
      |> Kernel.++(projection_value_issues(include, @manifest_include, "#{path}/include"))
      |> Kernel.++(manifest_exclude_issues(exclude, "#{path}/exclude"))
      |> maybe_issue(
        Enum.any?(@manifest_exclude, &(&1 in include)),
        "unsafe_manifest_projection",
        "#{path}/include"
      )
      |> maybe_issue(duplicates?(include), "unsafe_manifest_projection", "#{path}/include")
      |> maybe_issue(duplicates?(exclude), "unsafe_manifest_projection", "#{path}/exclude")

    {manifest, issues}
  end

  defp normalize_manifest_projection(_attrs, path),
    do: {%{}, [issue("unsafe_manifest_projection", path)]}

  defp normalize_workflow_state_projection(%{} = attrs, path) do
    attrs = stringify_keys(attrs)
    include = normalize_string_list(attrs["include"])

    workflow_state = %{
      "id" => attrs["id"],
      "include" => include
    }

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(unknown_key_issues(attrs, @known_workflow_state_keys, path))
      |> maybe_issue(
        not workflow_state_projection_id?(attrs["id"]),
        "unsafe_manifest_projection",
        "#{path}/id"
      )
      |> maybe_issue(include == [], "unsafe_manifest_projection", "#{path}/include")
      |> Kernel.++(projection_value_issues(include, @workflow_state_include, "#{path}/include"))
      |> maybe_issue(duplicates?(include), "unsafe_manifest_projection", "#{path}/include")

    {workflow_state, issues}
  end

  defp normalize_workflow_state_projection(_attrs, path),
    do: {%{}, [issue("unsafe_manifest_projection", path)]}

  defp projection_value_issues(values, allowed_values, path) do
    values
    |> Enum.with_index()
    |> Enum.flat_map(fn {value, index} ->
      cond do
        value in allowed_values ->
          []

        value in @manifest_exclude ->
          [issue("unsafe_manifest_projection", "#{path}/#{index}")]

        true ->
          [issue("unsafe_manifest_projection", "#{path}/#{index}")]
      end
    end)
  end

  defp manifest_exclude_issues(values, path) do
    values
    |> Enum.with_index()
    |> Enum.flat_map(fn {value, index} ->
      if value in @manifest_exclude do
        []
      else
        [issue("unsafe_manifest_projection", "#{path}/#{index}")]
      end
    end)
  end

  defp unsafe_issues(issues, attrs, path) do
    case ArtifactSafety.unsafe_path(attrs) do
      nil -> issues
      unsafe_path -> issues ++ [issue("unsafe_context_policy", json_pointer(path, unsafe_path))]
    end
  end

  defp unknown_key_issues(attrs, allowed_keys, path) do
    attrs
    |> Map.keys()
    |> Enum.reject(&(&1 in allowed_keys))
    |> Enum.map(&issue("unsafe_manifest_projection", "#{path}/#{escape_pointer(&1)}"))
  end

  defp maybe_issue(issues, true, code, path), do: issues ++ [issue(code, path)]
  defp maybe_issue(issues, false, _code, _path), do: issues

  defp context_projection_id?(value) when is_binary(value),
    do: Regex.match?(~r/^projection\.context\.[a-z][a-z0-9_.-]*$/, value)

  defp context_projection_id?(_value), do: false

  defp workflow_state_projection_id?(value) when is_binary(value),
    do: Regex.match?(~r/^projection\.workflow_state\.[a-z][a-z0-9_.-]*$/, value)

  defp workflow_state_projection_id?(_value), do: false

  defp normalize_string_list(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp normalize_string_list(_values), do: []

  defp duplicates?(values), do: length(values) != length(Enum.uniq(values))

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
