defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Authorizer do
  @moduledoc """
  Runtime authorization for workflow tool calls.

  This module checks transient model-proposed tool calls against the immutable
  compiled workflow grant contract and current app-managed registry. It never
  executes tools.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Registry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolCall
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant

  def authorize(%CompiledWorkflow{} = workflow, %Node{} = node, raw_calls, opts \\ []) do
    scope_kind = scope_kind(opts)

    with {:ok, %ToolGrant{} = grant} <- fetch_grant(workflow, node),
         :ok <- authorize_grant_policy(grant, opts),
         :ok <- authorize_retrieval_policy(workflow, grant),
         {:ok, calls} <- normalize_calls(raw_calls),
         {:ok, authorized_calls} <- authorize_calls(calls, grant, scope_kind) do
      {:ok, authorized_calls, metadata(grant, authorized_calls, "authorized", nil, workflow)}
    else
      {:error, issue, metadata} ->
        {:error, issue, metadata}

      {:error, issue} ->
        {:error, issue, blocked_metadata(node, issue)}
    end
  end

  defp fetch_grant(_workflow, %Node{tool_grant_ref: nil} = node) do
    {:error, issue("missing_tool_grant_ref", "#/nodes/#{node.id}/tool_grant_ref")}
  end

  defp fetch_grant(%CompiledWorkflow{} = workflow, %Node{} = node) do
    case Map.fetch(workflow.tool_grant_index || %{}, node.tool_grant_ref) do
      {:ok, %ToolGrant{} = grant} ->
        {:ok, grant}

      :error ->
        {:error, issue("unknown_tool_grant_ref", "#/nodes/#{node.id}/tool_grant_ref")}
    end
  end

  defp authorize_grant_policy(%ToolGrant{} = grant, opts) do
    approval_present? = Keyword.get(opts, :approval_present?, false)

    case ApprovalPolicy.runtime_decision(grant.side_effect_class, grant.approval_required,
           approval_present?: approval_present?
         ) do
      :ok ->
        :ok

      {:error, :tool_approval_missing} ->
        {:error,
         issue("tool_approval_missing", "#/tool_grants/#{grant.id}",
           tool_grant_ref: grant.id,
           side_effect_class: grant.side_effect_class,
           approval_required: grant.approval_required,
           blocked_reason: "tool_approval_missing"
         ), metadata(grant, [], "blocked", "tool_approval_missing")}

      {:error, reason} ->
        reason = to_string(reason)

        {:error,
         issue("unauthorized_tool_call", "#/tool_grants/#{grant.id}",
           tool_grant_ref: grant.id,
           side_effect_class: grant.side_effect_class,
           approval_required: grant.approval_required,
           blocked_reason: reason
         ), metadata(grant, [], "blocked", reason)}
    end
  end

  defp authorize_retrieval_policy(%CompiledWorkflow{} = workflow, %ToolGrant{} = grant) do
    if valid_retrieval_policy?(workflow) do
      :ok
    else
      blocked_reason = "invalid_retrieval_policy"

      {:error,
       issue("unauthorized_tool_call", "#/context_policy/retrieval",
         tool_grant_ref: grant.id,
         side_effect_class: grant.side_effect_class,
         approval_required: grant.approval_required,
         blocked_reason: blocked_reason
       ), metadata(grant, [], "blocked", blocked_reason, workflow)}
    end
  end

  defp normalize_calls(raw_calls) do
    {calls, issues} = ToolCall.normalize_many(raw_calls)

    cond do
      issues != [] ->
        issue = List.first(issues)
        {:error, issue, %{"tool_authorization_status" => "blocked"}}

      calls == [] ->
        {:error,
         issue("unauthorized_tool_call", "#/tool_calls", blocked_reason: "empty_tool_calls"),
         %{"tool_authorization_status" => "blocked", "blocked_reason" => "empty_tool_calls"}}

      true ->
        {:ok, calls}
    end
  end

  defp authorize_calls(calls, %ToolGrant{} = grant, scope_kind) do
    Enum.reduce_while(calls, {:ok, []}, fn call, {:ok, authorized_calls} ->
      case authorize_call(call, grant, scope_kind) do
        :ok -> {:cont, {:ok, authorized_calls ++ [call]}}
        {:error, issue, metadata} -> {:halt, {:error, issue, metadata}}
      end
    end)
  end

  defp authorize_call(%ToolCall{} = call, %ToolGrant{} = grant, scope_kind) do
    with {:ok, %ToolDefinition{} = definition} <- fetch_definition(call, grant),
         :ok <- ensure_granted(call, grant),
         :ok <- ensure_scope(definition, scope_kind),
         :ok <- validate_arguments(call, definition) do
      :ok
    else
      {:error, issue, metadata} ->
        {:error, issue, metadata}

      {:error, issue} ->
        {:error, issue, metadata(grant, [call], "blocked", issue_blocked_reason(issue))}
    end
  end

  defp fetch_definition(%ToolCall{} = call, %ToolGrant{} = grant) do
    case Registry.fetch(call.name) do
      {:ok, definition} ->
        {:ok, definition}

      {:error, :unknown_tool} ->
        {:error,
         issue("unauthorized_tool_call", "#/tool_calls/#{call.name}",
           tool_name: safe_tool_name(call.name),
           tool_grant_ref: grant.id,
           blocked_reason: "unknown_tool"
         ), metadata(grant, [call], "blocked", "unknown_tool")}
    end
  end

  defp ensure_granted(%ToolCall{} = call, %ToolGrant{} = grant) do
    if Enum.any?(grant.tools, &(&1["name"] == call.name)) do
      :ok
    else
      {:error,
       issue("unauthorized_tool_call", "#/tool_calls/#{call.name}",
         tool_name: safe_tool_name(call.name),
         tool_grant_ref: grant.id,
         blocked_reason: "tool_not_granted"
       ), metadata(grant, [call], "blocked", "tool_not_granted")}
    end
  end

  defp ensure_scope(%ToolDefinition{} = definition, scope_kind) do
    if scope_kind in definition.scope_kinds do
      :ok
    else
      {:error,
       issue("unauthorized_tool_call", "#/tool_calls/#{definition.name}",
         tool_name: definition.name,
         blocked_reason: "scope_not_allowed"
       )}
    end
  end

  defp validate_arguments(%ToolCall{} = call, %ToolDefinition{} = definition) do
    case SchemaValidator.validate_decoded(definition.parameters, call.arguments) do
      {:ok, _validated} ->
        :ok

      {:error, _issues} ->
        {:error,
         issue("invalid_tool_argument_schema", "#/tool_calls/#{call.name}/arguments",
           tool_name: safe_tool_name(call.name),
           argument_hash: call.argument_hash,
           argument_field_names: call.argument_field_names,
           blocked_reason: "invalid_tool_argument_schema"
         )}
    end
  end

  defp metadata(%ToolGrant{} = grant, calls, status, blocked_reason),
    do: metadata(grant, calls, status, blocked_reason, nil)

  defp metadata(%ToolGrant{} = grant, calls, status, blocked_reason, workflow) do
    %{
      "tool_grant_ref" => grant.id,
      "side_effect_class" => grant.side_effect_class,
      "approval_required" => grant.approval_required,
      "tool_authorization_status" => status,
      "blocked_reason" => blocked_reason,
      "tool_names" => Enum.map(calls, & &1.name),
      "argument_hashes" => Enum.map(calls, & &1.argument_hash),
      "argument_field_names" => calls |> Enum.flat_map(& &1.argument_field_names) |> Enum.uniq()
    }
    |> Map.merge(retrieval_metadata(workflow, status))
    |> reject_empty()
    |> safe_metadata()
  end

  defp valid_retrieval_policy?(%CompiledWorkflow{
         context_policy: %{
           "retrieval" => %{
             "scope_source" => "trusted_runtime_scope",
             "top_k" => top_k,
             "tool_scope_intersection" => true
           },
           "organization_scope" => %{
             "scope_source" => "trusted_runtime_scope",
             "allow_artifact_tenant_ids" => false,
             "allow_global_tenant_search" => false
           }
         }
       })
       when is_integer(top_k) and top_k >= 1 and top_k <= 5,
       do: true

  defp valid_retrieval_policy?(_workflow), do: false

  defp retrieval_metadata(
         %CompiledWorkflow{
           context_policy: %{
             "context_policy_ref" => policy_ref,
             "retrieval" => retrieval,
             "organization_scope" => organization_scope
           }
         },
         status
       ) do
    %{
      "retrieval_policy_ref" => policy_ref,
      "retrieval_policy_status" => retrieval_policy_status(status),
      "retrieval_scope_mode" => Map.get(retrieval, "scope"),
      "retrieval_mode" => Map.get(retrieval, "mode"),
      "retrieval_top_k" => Map.get(retrieval, "top_k"),
      "organization_scope_mode" => Map.get(organization_scope, "mode")
    }
  end

  defp retrieval_metadata(_workflow, _status), do: %{}

  defp retrieval_policy_status("authorized"), do: "valid"
  defp retrieval_policy_status("blocked"), do: "blocked"
  defp retrieval_policy_status(_status), do: nil

  defp blocked_metadata(%Node{} = node, issue) do
    %{
      "tool_grant_ref" => node.tool_grant_ref,
      "tool_authorization_status" => "blocked",
      "blocked_reason" => issue_blocked_reason(issue)
    }
    |> reject_empty()
    |> safe_metadata()
  end

  defp safe_metadata(metadata) do
    if ArtifactSafety.safe?(metadata),
      do: metadata,
      else: %{"tool_authorization_status" => "blocked"}
  end

  defp issue(code, path, attrs \\ []) do
    code
    |> SchemaValidator.issue(path)
    |> Map.merge(Map.new(attrs))
  end

  defp issue_blocked_reason(%{blocked_reason: reason}) when is_binary(reason), do: reason
  defp issue_blocked_reason(%{code: code}) when is_binary(code), do: code
  defp issue_blocked_reason(_issue), do: "unauthorized_tool_call"

  defp scope_kind(opts) do
    opts
    |> Keyword.get(:scope_kind, "tenant")
    |> to_string()
  end

  defp safe_tool_name(name) when is_binary(name), do: String.slice(name, 0, 120)
  defp safe_tool_name(_name), do: nil

  defp reject_empty(map) do
    map
    |> Enum.reject(fn
      {_key, nil} -> true
      {_key, ""} -> true
      {_key, []} -> true
      {_key, value} when is_map(value) -> map_size(value) == 0
      _entry -> false
    end)
    |> Map.new()
  end
end
