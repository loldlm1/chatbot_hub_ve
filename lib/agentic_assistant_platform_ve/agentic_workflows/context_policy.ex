defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy do
  @moduledoc """
  Normalizes Phase 63 context, memory, retrieval, and projection policy.

  Source bundles may declare graph-visible policy metadata only. This module
  produces a safe summary for workflow versions and later shadow runtime use;
  it does not assemble prompts, call RAG, execute tools, or authorize tenant
  scope.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ManifestProjectionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.MemoryPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.RetrievalPolicy

  @policy_operation_types ~w(assemble_context retrieve_context select_agent_memory)
  @known_context_keys ~w(
    id
    agent_memory
    recent_messages
    compaction
    retrieval
    organization_scope
    prompt_content_visibility
    manifest_projection
    workflow_state_projection
  )

  @enforce_keys [
    :id,
    :agent_memory,
    :recent_messages,
    :compaction,
    :retrieval,
    :organization_scope,
    :prompt_content_visibility,
    :manifest_projection,
    :workflow_state_projection
  ]
  defstruct [
    :id,
    :agent_memory,
    :recent_messages,
    :compaction,
    :retrieval,
    :organization_scope,
    :prompt_content_visibility,
    :manifest_projection,
    :workflow_state_projection
  ]

  def normalize_bundle(sidecar_json, compiled_workflow_json) do
    sidecar_policy = get_in_if_map(sidecar_json, ["policies", "context"])
    compiled_policy = get_in_if_map(compiled_workflow_json, ["context_policy"])

    {sidecar_summary, sidecar_issues} =
      normalize_source_policy(sidecar_policy, "#/policies/context")

    {compiled_summary, compiled_issues} =
      normalize_source_policy(compiled_policy, "#/context_policy")

    policy_id = policy_id(sidecar_policy) || policy_id(compiled_policy)

    issues =
      sidecar_issues ++
        compiled_issues ++
        consistency_issues(sidecar_summary, compiled_summary) ++
        sidecar_policy_ref_issues(sidecar_json, policy_id) ++
        compiled_policy_ref_issues(compiled_workflow_json, policy_id)

    summary =
      cond do
        issues != [] -> %{}
        compiled_summary != %{} -> compiled_summary
        true -> sidecar_summary
      end

    {summary, issues}
  end

  def normalize(attrs, opts \\ [])

  def normalize(%{} = attrs, opts) do
    path = Keyword.get(opts, :path, "#/context_policy")
    attrs = stringify_keys(attrs)

    {memory, memory_issues} =
      normalize_component(
        MemoryPolicy.normalize(
          attrs["agent_memory"],
          attrs["recent_messages"],
          attrs["compaction"],
          path: path
        )
      )

    {retrieval, retrieval_issues} =
      normalize_component(
        RetrievalPolicy.normalize(
          attrs["retrieval"],
          attrs["organization_scope"],
          path: path
        )
      )

    {projection, projection_issues} =
      normalize_component(
        ManifestProjectionPolicy.normalize(
          attrs["manifest_projection"],
          attrs["workflow_state_projection"],
          path: path
        )
      )

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(unknown_key_issues(attrs, path))
      |> maybe_issue(not context_policy_id?(attrs["id"]), "invalid_context_policy", "#{path}/id")
      |> maybe_issue(
        attrs["prompt_content_visibility"] != "metadata_only",
        "invalid_context_policy",
        "#{path}/prompt_content_visibility"
      )
      |> Kernel.++(memory_issues)
      |> Kernel.++(retrieval_issues)
      |> Kernel.++(projection_issues)

    if issues == [] do
      {:ok,
       %__MODULE__{
         id: attrs["id"],
         agent_memory: memory["agent_memory"],
         recent_messages: memory["recent_messages"],
         compaction: memory["compaction"],
         retrieval: retrieval["retrieval"],
         organization_scope: retrieval["organization_scope"],
         prompt_content_visibility: attrs["prompt_content_visibility"],
         manifest_projection: projection["manifest_projection"],
         workflow_state_projection: projection["workflow_state_projection"]
       }}
    else
      {:error, issues}
    end
  end

  def normalize(_attrs, opts) do
    path = Keyword.get(opts, :path, "#/context_policy")
    {:error, [issue("invalid_context_policy", path)]}
  end

  def to_summary(%__MODULE__{} = policy) do
    %{
      "id" => policy.id,
      "context_policy_ref" => policy.id,
      "prompt_content_visibility" => policy.prompt_content_visibility,
      "agent_memory" => policy.agent_memory,
      "recent_messages" => policy.recent_messages,
      "compaction" => policy.compaction,
      "retrieval" => policy.retrieval,
      "organization_scope" => policy.organization_scope,
      "manifest_projection" => policy.manifest_projection,
      "workflow_state_projection" => policy.workflow_state_projection
    }
  end

  def issue(code, path, attrs \\ %{}) do
    attrs
    |> Map.new()
    |> Map.put(:code, code)
    |> Map.put(:source, "workflow")
    |> Map.put(:path, path)
  end

  defp normalize_source_policy(nil, path), do: {%{}, [issue("invalid_context_policy", path)]}

  defp normalize_source_policy(policy, path) do
    case normalize(policy, path: path) do
      {:ok, policy} -> {to_summary(policy), []}
      {:error, issues} -> {%{}, issues}
    end
  end

  defp normalize_component({:ok, value}), do: {value, []}
  defp normalize_component({:error, issues}), do: {%{}, issues}

  defp consistency_issues(sidecar_summary, compiled_summary) do
    cond do
      sidecar_summary == %{} or compiled_summary == %{} ->
        []

      sidecar_summary == compiled_summary ->
        []

      true ->
        [issue("invalid_context_policy", "#/context_policy")]
    end
  end

  defp sidecar_policy_ref_issues(%{"operations" => operations}, policy_id)
       when is_list(operations) do
    operations
    |> Enum.with_index()
    |> Enum.flat_map(fn {operation, index} ->
      case operation do
        %{"type" => type} when type in @policy_operation_types ->
          policy_ref_issue(operation["policy_ref"], policy_id, "#/operations/#{index}/policy_ref")

        _operation ->
          []
      end
    end)
  end

  defp sidecar_policy_ref_issues(_sidecar_json, _policy_id), do: []

  defp compiled_policy_ref_issues(%{"nodes" => nodes}, policy_id) when is_list(nodes) do
    nodes
    |> Enum.with_index()
    |> Enum.flat_map(fn {node, index} ->
      case node do
        %{"operation_type" => type} when type in @policy_operation_types ->
          policy_ref_issue(node["policy_ref"], policy_id, "#/nodes/#{index}/policy_ref")

        _node ->
          []
      end
    end)
  end

  defp compiled_policy_ref_issues(_compiled_workflow_json, _policy_id), do: []

  defp policy_ref_issue(policy_ref, policy_id, _path)
       when is_binary(policy_ref) and is_binary(policy_id) and policy_ref == policy_id,
       do: []

  defp policy_ref_issue(policy_ref, _policy_id, path) do
    [issue("context_policy_ref_not_found", path, policy_ref: safe_policy_ref(policy_ref))]
  end

  defp unsafe_issues(issues, attrs, path) do
    case ArtifactSafety.unsafe_path(attrs) do
      nil -> issues
      unsafe_path -> issues ++ [issue("unsafe_context_policy", json_pointer(path, unsafe_path))]
    end
  end

  defp unknown_key_issues(attrs, path) do
    attrs
    |> Map.keys()
    |> Enum.reject(&(&1 in @known_context_keys))
    |> Enum.map(&issue("invalid_context_policy", "#{path}/#{escape_pointer(&1)}"))
  end

  defp maybe_issue(issues, true, code, path), do: issues ++ [issue(code, path)]
  defp maybe_issue(issues, false, _code, _path), do: issues

  defp context_policy_id?(value) when is_binary(value),
    do: Regex.match?(~r/^policy\.context\.[a-z][a-z0-9_.-]*$/, value)

  defp context_policy_id?(_value), do: false

  defp policy_id(%{} = attrs) do
    id = Map.get(attrs, "id") || Map.get(attrs, :id)
    if context_policy_id?(id), do: id
  end

  defp policy_id(_attrs), do: nil

  defp safe_policy_ref(value) when is_binary(value), do: String.slice(value, 0, 200)
  defp safe_policy_ref(_value), do: nil

  defp get_in_if_map(%{} = map, path), do: get_in(map, path)
  defp get_in_if_map(_map, _path), do: nil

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
