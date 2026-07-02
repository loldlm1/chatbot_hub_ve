defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant do
  @moduledoc """
  Normalized workflow-version tool grant metadata.

  Grants are permission metadata. They never execute tools by themselves and
  must not contain raw tool arguments, raw tool results, credentials, tokens,
  authorization headers, provider payloads, prompts, customer messages, or
  hidden reasoning.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Registry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition

  @id_regex ~r/^grant\.[a-z][a-z0-9_.-]*$/
  @argument_policies ~w(validate_before_execution)
  @result_projections ~w(safe_tool_metadata)

  @enforce_keys [
    :id,
    :side_effect_class,
    :approval_required,
    :tools,
    :argument_policy,
    :result_projection
  ]
  defstruct [
    :id,
    :side_effect_class,
    :approval_required,
    :tools,
    :argument_policy,
    :result_projection
  ]

  def normalize_many(grants) when is_list(grants) do
    grants
    |> Enum.with_index()
    |> Enum.reduce({[], []}, fn {grant_attrs, index}, {grants, issues} ->
      case normalize(grant_attrs, path: "#/tool_grants/#{index}") do
        {:ok, grant} -> {[grant | grants], issues}
        {:error, grant_issues} -> {grants, issues ++ grant_issues}
      end
    end)
    |> then(fn {grants, issues} ->
      {Enum.reverse(grants), issues ++ duplicate_id_issues(grants)}
    end)
  end

  def normalize_many(_grants), do: {[], [issue("invalid_tool_grant", "#/tool_grants")]}

  def normalize(attrs, opts \\ [])

  def normalize(%{} = attrs, opts) do
    path = Keyword.get(opts, :path, "#/tool_grants")
    attrs = stringify_keys(attrs)

    issues =
      []
      |> maybe_issue(not ArtifactSafety.safe?(attrs), "unsafe_tool_grant_metadata", path)
      |> Kernel.++(base_issues(attrs, path))

    {tools, tool_issues} = normalize_tools(attrs["tools"], attrs["side_effect_class"], path)
    issues = issues ++ tool_issues

    issues =
      issues ++
        case ApprovalPolicy.validate_grant_policy(
               attrs["side_effect_class"],
               attrs["approval_required"]
             ) do
          :ok -> []
          {:error, :approval_required} -> [issue("tool_approval_policy_required", path)]
          {:error, :unknown_side_effect_class} -> [issue("tool_side_effect_class_mismatch", path)]
          {:error, _reason} -> [issue("invalid_tool_grant", path)]
        end

    if issues == [] do
      {:ok,
       %__MODULE__{
         id: attrs["id"],
         side_effect_class: attrs["side_effect_class"],
         approval_required: attrs["approval_required"],
         tools: tools,
         argument_policy: attrs["argument_policy"],
         result_projection: attrs["result_projection"]
       }}
    else
      {:error, issues}
    end
  end

  def normalize(_attrs, opts) do
    path = Keyword.get(opts, :path, "#/tool_grants")
    {:error, [issue("invalid_tool_grant", path)]}
  end

  def to_ref(%__MODULE__{} = grant) do
    %{
      "id" => grant.id,
      "side_effect_class" => grant.side_effect_class,
      "approval_required" => grant.approval_required,
      "argument_policy" => grant.argument_policy,
      "result_projection" => grant.result_projection,
      "tools" => grant.tools
    }
  end

  def approval_summary(grants) when is_list(grants) do
    %{
      "items" =>
        Enum.map(grants, fn %__MODULE__{} = grant ->
          %{
            "tool_grant_ref" => grant.id,
            "side_effect_class" => grant.side_effect_class,
            "approval_required" => grant.approval_required,
            "phase_62_executable" =>
              ApprovalPolicy.executable_in_phase62?(grant.side_effect_class)
          }
        end)
    }
  end

  def issue(code, path, attrs \\ %{}) do
    attrs =
      attrs
      |> Map.new(fn {key, value} -> {key, value} end)
      |> Map.put(:code, code)
      |> Map.put(:source, "workflow")
      |> Map.put(:path, path)

    attrs
  end

  defp base_issues(attrs, path) do
    []
    |> maybe_issue(not valid_id?(attrs["id"]), "invalid_tool_grant", "#{path}/id")
    |> maybe_issue(
      not ApprovalPolicy.valid_side_effect_class?(attrs["side_effect_class"]),
      "tool_side_effect_class_mismatch",
      "#{path}/side_effect_class"
    )
    |> maybe_issue(
      not is_boolean(attrs["approval_required"]),
      "invalid_tool_grant",
      "#{path}/approval_required"
    )
    |> maybe_issue(
      attrs["argument_policy"] not in @argument_policies,
      "invalid_tool_grant",
      "#{path}/argument_policy"
    )
    |> maybe_issue(
      attrs["result_projection"] not in @result_projections,
      "invalid_tool_grant",
      "#{path}/result_projection"
    )
  end

  defp normalize_tools(tools, side_effect_class, path) when is_list(tools) and tools != [] do
    normalized =
      tools
      |> Enum.with_index()
      |> Enum.map(fn {tool_ref, index} ->
        normalize_tool_ref(tool_ref, side_effect_class, "#{path}/tools/#{index}")
      end)

    tools =
      Enum.flat_map(normalized, fn
        {:ok, tool} -> [tool]
        {:error, _issues} -> []
      end)

    issues =
      normalized
      |> Enum.flat_map(fn
        {:ok, _tool} -> []
        {:error, issues} -> issues
      end)
      |> Kernel.++(duplicate_tool_issues(tools, path))

    {tools, issues}
  end

  defp normalize_tools(_tools, _side_effect_class, path),
    do: {[], [issue("invalid_tool_grant", "#{path}/tools")]}

  defp normalize_tool_ref(%{} = attrs, side_effect_class, path) do
    attrs = stringify_keys(attrs)
    name = attrs["name"]

    case Registry.fetch(name) do
      {:ok, %ToolDefinition{} = definition} ->
        issues =
          []
          |> maybe_issue(
            attrs["source"] != definition.source_ref,
            "unknown_tool_ref",
            "#{path}/source",
            tool_name: name
          )
          |> maybe_issue(
            attrs["schema_version"] != definition.schema_version,
            "tool_schema_hash_mismatch",
            "#{path}/schema_version",
            tool_name: name
          )
          |> maybe_issue(
            present?(attrs["schema_hash"]) and attrs["schema_hash"] != definition.schema_hash,
            "tool_schema_hash_mismatch",
            "#{path}/schema_hash",
            tool_name: name
          )
          |> maybe_issue(
            not present?(attrs["schema_hash"]),
            "tool_schema_hash_mismatch",
            "#{path}/schema_hash",
            tool_name: name
          )
          |> maybe_issue(
            side_effect_class != definition.side_effect_class,
            "tool_side_effect_class_mismatch",
            "#{path}/side_effect_class",
            tool_name: name,
            side_effect_class: definition.side_effect_class
          )

        if issues == [] do
          {:ok,
           %{
             "name" => definition.name,
             "schema_version" => definition.schema_version,
             "schema_hash" => definition.schema_hash,
             "source" => definition.source_ref
           }}
        else
          {:error, issues}
        end

      {:error, :unknown_tool} ->
        {:error, [issue("unknown_tool_ref", "#{path}/name", tool_name: safe_tool_name(name))]}
    end
  end

  defp normalize_tool_ref(_attrs, _side_effect_class, path),
    do: {:error, [issue("invalid_tool_grant", path)]}

  defp duplicate_tool_issues(tools, path) do
    tools
    |> Enum.map(& &1["name"])
    |> Enum.frequencies()
    |> Enum.flat_map(fn
      {_name, 1} -> []
      {name, _count} -> [issue("invalid_tool_grant", "#{path}/tools", tool_name: name)]
    end)
  end

  defp duplicate_id_issues(grants) do
    grants
    |> Enum.map(& &1.id)
    |> Enum.frequencies()
    |> Enum.flat_map(fn
      {_id, 1} -> []
      {id, _count} -> [issue("invalid_tool_grant", "#/tool_grants", tool_grant_ref: id)]
    end)
  end

  defp maybe_issue(issues, condition, code, path, attrs \\ [])

  defp maybe_issue(issues, true, code, path, attrs),
    do: issues ++ [issue(code, path, Map.new(attrs))]

  defp maybe_issue(issues, false, _code, _path, _attrs), do: issues

  defp valid_id?(value) when is_binary(value), do: Regex.match?(@id_regex, value)
  defp valid_id?(_value), do: false

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp stringify_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp safe_tool_name(value) when is_binary(value), do: String.slice(value, 0, 120)
  defp safe_tool_name(_value), do: nil
end
