defmodule AgenticAssistantPlatformVe.AgenticWorkflows.RetrievalPolicy do
  @moduledoc """
  Normalizes graph-visible retrieval and organization-scope policy metadata.

  Workflow artifacts may describe retrieval limits and scope derivation, but
  they may not provide tenant ids, public ids, allowlists, or global-search
  authority. Runtime retrieval scope must come from trusted runtime scope.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @scopes ~w(owner_derived explicit_knowledge_scope_only)
  @scope_sources ~w(trusted_runtime_scope)
  @modes ~w(none lexical vector hybrid)
  @live_facts ~w(disabled server_authorized_optional server_authorized_required)
  @organization_modes ~w(tenant_only explicit_knowledge_scope_only)
  @known_retrieval_keys ~w(
    scope
    scope_source
    mode
    top_k
    live_facts
    trace_projection
    tool_scope_intersection
  )
  @known_organization_keys ~w(
    mode
    scope_source
    allow_artifact_tenant_ids
    allow_global_tenant_search
  )
  @forbidden_scope_keys MapSet.new(~w(
    all_tenants
    allowed_tenant_ids
    allowed_tenant_public_ids
    allowed_tenants
    global_tenant_search
    knowledge_scope_tenant_ids
    organization_tenant_ids
    tenant_allowlist
    tenant_id
    tenant_ids
    tenant_public_id
    tenant_public_ids
  ))

  def normalize(retrieval, organization_scope, opts \\ []) do
    path = Keyword.get(opts, :path, "#/context_policy")

    {retrieval, retrieval_issues} = normalize_retrieval(retrieval, "#{path}/retrieval")

    {organization_scope, organization_issues} =
      normalize_organization_scope(organization_scope, "#{path}/organization_scope")

    issues = retrieval_issues ++ organization_issues

    if issues == [] do
      {:ok,
       %{
         "retrieval" => retrieval,
         "organization_scope" => organization_scope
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

  defp normalize_retrieval(%{} = attrs, path) do
    attrs = stringify_keys(attrs)

    retrieval =
      %{
        "scope" => attrs["scope"],
        "scope_source" => attrs["scope_source"],
        "mode" => attrs["mode"],
        "top_k" => attrs["top_k"],
        "live_facts" => attrs["live_facts"],
        "tool_scope_intersection" => attrs["tool_scope_intersection"]
      }
      |> maybe_put("trace_projection", attrs["trace_projection"])

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(scope_expansion_issues(attrs, path))
      |> Kernel.++(
        unknown_key_issues(attrs, @known_retrieval_keys, path, "invalid_retrieval_policy")
      )
      |> maybe_issue(attrs["scope"] not in @scopes, "invalid_retrieval_policy", "#{path}/scope")
      |> maybe_issue(
        attrs["scope_source"] not in @scope_sources,
        "retrieval_scope_expansion_forbidden",
        "#{path}/scope_source"
      )
      |> maybe_issue(attrs["mode"] not in @modes, "invalid_retrieval_policy", "#{path}/mode")
      |> maybe_issue(not top_k?(attrs["top_k"]), "invalid_retrieval_policy", "#{path}/top_k")
      |> maybe_issue(
        attrs["live_facts"] not in @live_facts,
        "invalid_retrieval_policy",
        "#{path}/live_facts"
      )
      |> maybe_issue(
        attrs["tool_scope_intersection"] != true,
        "retrieval_scope_expansion_forbidden",
        "#{path}/tool_scope_intersection"
      )
      |> maybe_issue(
        present?(attrs["trace_projection"]) and not safe_ref?(attrs["trace_projection"]),
        "invalid_retrieval_policy",
        "#{path}/trace_projection"
      )

    {retrieval, issues}
  end

  defp normalize_retrieval(_attrs, path), do: {%{}, [issue("invalid_retrieval_policy", path)]}

  defp normalize_organization_scope(%{} = attrs, path) do
    attrs = stringify_keys(attrs)

    organization_scope = %{
      "mode" => attrs["mode"],
      "scope_source" => attrs["scope_source"],
      "allow_artifact_tenant_ids" => attrs["allow_artifact_tenant_ids"],
      "allow_global_tenant_search" => attrs["allow_global_tenant_search"]
    }

    issues =
      []
      |> unsafe_issues(attrs, path)
      |> Kernel.++(scope_expansion_issues(attrs, path))
      |> Kernel.++(
        unknown_key_issues(
          attrs,
          @known_organization_keys,
          path,
          "invalid_organization_scope_policy"
        )
      )
      |> maybe_issue(
        attrs["mode"] not in @organization_modes,
        "invalid_organization_scope_policy",
        "#{path}/mode"
      )
      |> maybe_issue(
        attrs["scope_source"] not in @scope_sources,
        "retrieval_scope_expansion_forbidden",
        "#{path}/scope_source"
      )
      |> maybe_issue(
        attrs["allow_artifact_tenant_ids"] != false,
        "retrieval_scope_expansion_forbidden",
        "#{path}/allow_artifact_tenant_ids"
      )
      |> maybe_issue(
        attrs["allow_global_tenant_search"] != false,
        "retrieval_scope_expansion_forbidden",
        "#{path}/allow_global_tenant_search"
      )

    {organization_scope, issues}
  end

  defp normalize_organization_scope(_attrs, path),
    do: {%{}, [issue("invalid_organization_scope_policy", path)]}

  defp scope_expansion_issues(value, path), do: scope_expansion_issues(value, path, [])

  defp scope_expansion_issues(%{} = value, path, pointer_path) do
    value
    |> Enum.flat_map(fn {key, nested_value} ->
      normalized_key = normalize_key(key)
      current_path = pointer_path ++ [key]

      cond do
        MapSet.member?(@forbidden_scope_keys, normalized_key) ->
          [issue("retrieval_scope_expansion_forbidden", json_pointer(path, current_path))]

        normalized_key == "allow_artifact_tenant_ids" and nested_value != false ->
          [issue("retrieval_scope_expansion_forbidden", json_pointer(path, current_path))]

        normalized_key == "allow_global_tenant_search" and nested_value != false ->
          [issue("retrieval_scope_expansion_forbidden", json_pointer(path, current_path))]

        true ->
          scope_expansion_issues(nested_value, path, current_path)
      end
    end)
  end

  defp scope_expansion_issues(value, path, pointer_path) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.flat_map(fn {nested_value, index} ->
      scope_expansion_issues(nested_value, path, pointer_path ++ [index])
    end)
  end

  defp scope_expansion_issues(_value, _path, _pointer_path), do: []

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

  defp top_k?(value) when is_integer(value), do: value >= 1 and value <= 5
  defp top_k?(_value), do: false

  defp safe_ref?(value) when is_binary(value) do
    value = String.trim(value)
    value != "" and String.length(value) <= 200 and ArtifactSafety.safe?(value)
  end

  defp safe_ref?(_value), do: false

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp stringify_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp normalize_key(key) do
    key
    |> to_string()
    |> String.downcase()
    |> String.replace("-", "_")
  end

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
