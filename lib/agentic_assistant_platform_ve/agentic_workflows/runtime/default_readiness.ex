defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.DefaultReadiness do
  @moduledoc """
  Phase 69 default readiness verification and audit-backed sealing.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryObservations
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Audit.Event
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @environment "staging"
  @rollout_scope "assignment_default"
  @surface "storefront"
  @workflow_contract "planned_tool_answer"
  @audit_action "runtime.agentic_workflow.default_readiness"
  @target_type "agentic_workflow_default_readiness"

  def verify(owner_scope, workflow, version, opts \\ [])

  def verify(owner_scope, %Workflow{} = workflow, %WorkflowVersion{} = version, opts) do
    with {:ok, runtime_scope} <- runtime_scope(owner_scope),
         :ok <- ensure_default_scope(opts),
         {:ok, observation} <- default_observation(owner_scope, workflow, version, opts) do
      preflight = preflight(runtime_scope, workflow, version)
      seal = readiness_seal(runtime_scope, preflight, version)

      summary =
        observation
        |> Map.merge(preflight)
        |> Map.put("readiness_seal", seal)
        |> Map.put("readiness_status", readiness_status(preflight, seal))
        |> reject_empty()

      if ArtifactSafety.safe?(summary), do: {:ok, summary}, else: {:error, :unsafe_metadata}
    end
  end

  def verify(_owner_scope, _workflow, _version, _opts), do: {:error, :not_found}

  def seal(owner_scope, workflow, version, opts \\ [])

  def seal(owner_scope, %Workflow{} = workflow, %WorkflowVersion{} = version, opts) do
    with {:ok, runtime_scope} <- runtime_scope(owner_scope),
         {:ok, summary} <- verify(owner_scope, workflow, version, opts),
         :ok <- ensure_preflight_ready(summary),
         {:ok, event} <- record_seal(runtime_scope, workflow, version, summary) do
      seal = %{
        "status" => "sealed",
        "sealed_at" => iso8601(event.inserted_at)
      }

      {:ok,
       summary
       |> Map.put("readiness_seal", seal)
       |> Map.put("readiness_status", "default_ready")}
    end
  end

  def seal(_owner_scope, _workflow, _version, _opts), do: {:error, :not_found}

  defp default_observation(owner_scope, workflow, version, opts) do
    CanaryObservations.default_observation_summary(owner_scope, workflow, version,
      assistant_surface: @surface,
      environment: @environment,
      rollout_scope: @rollout_scope,
      min_default_turns: option(opts, :min_default_turns, 10),
      max_observation_records: option(opts, :max_observation_records, 500)
    )
  end

  defp preflight(runtime_scope, workflow, version) do
    config = [
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      environment: @environment,
      rollout_scope: @rollout_scope,
      tenant_public_ids: [runtime_scope.tenant_public_id],
      min_live_eval_required: true
    ]

    preflight =
      case LiveAssignmentResolver.resolve(runtime_scope,
             config: config,
             workflow_contract: @workflow_contract,
             default_readiness_required: false,
             audit: false
           ) do
        {:assignment, loaded, metadata} ->
          assignment_preflight(metadata, loaded, workflow, version)

        {:error, reason, metadata} ->
          %{
            "preflight_status" => "blocked",
            "blocked_reason" => safe_reason(reason),
            "workflow_runtime_source" => metadata["workflow_runtime_source"],
            "assignment_public_id" => metadata["assignment_public_id"],
            "default_strategy" => metadata["default_strategy"],
            "default_selection" => metadata["default_selection"]
          }

        {:static, metadata} ->
          %{
            "preflight_status" => "blocked",
            "blocked_reason" => metadata["blocked_reason"] || "not_selected",
            "workflow_runtime_source" => metadata["workflow_runtime_source"]
          }
      end

    reject_empty(preflight)
  end

  defp assignment_preflight(metadata, loaded, workflow, version) do
    if loaded.workflow.id == workflow.id and loaded.workflow_version.id == version.id do
      %{
        "preflight_status" => "ready",
        "blocked_reason" => nil,
        "workflow_runtime_source" => metadata["workflow_runtime_source"],
        "assignment_public_id" => metadata["assignment_public_id"],
        "gate_decision_public_id" => metadata["gate_decision_public_id"],
        "live_eval_run_public_id" => metadata["live_eval_run_public_id"],
        "default_strategy" => metadata["default_strategy"],
        "default_selection" => metadata["default_selection"]
      }
    else
      %{
        "preflight_status" => "blocked",
        "blocked_reason" => "assignment_version_mismatch",
        "workflow_runtime_source" => metadata["workflow_runtime_source"],
        "default_strategy" => metadata["default_strategy"],
        "default_selection" => metadata["default_selection"]
      }
    end
  end

  defp readiness_status(%{"preflight_status" => "ready"}, %{"status" => "sealed"}),
    do: "default_ready"

  defp readiness_status(%{"preflight_status" => "ready"}, _seal), do: "default_unsealed"
  defp readiness_status(_preflight, _seal), do: "default_blocked"

  defp readiness_seal(runtime_scope, %{"assignment_public_id" => assignment_public_id}, version)
       when is_binary(assignment_public_id) do
    case latest_matching_seal(runtime_scope, assignment_public_id, version) do
      %Event{} = event ->
        %{"status" => "sealed", "sealed_at" => iso8601(event.inserted_at)}

      nil ->
        %{"status" => "missing"}
    end
  end

  defp readiness_seal(_runtime_scope, _preflight, _version), do: %{"status" => "missing"}

  defp latest_matching_seal(runtime_scope, assignment_public_id, version) do
    Event
    |> where([event], event.tenant_id == ^runtime_scope.tenant_id)
    |> where([event], event.action == ^@audit_action)
    |> where([event], event.target_type == ^@target_type)
    |> where([event], event.target_id == ^version.public_id)
    |> where_metadata_equals("assignment_public_id", assignment_public_id)
    |> where_metadata_equals("workflow_version_public_id", version.public_id)
    |> where_metadata_equals("graph_hash", version.graph_hash)
    |> where_metadata_equals("sidecar_hash", version.sidecar_hash)
    |> where_metadata_equals("compiled_hash", version.compiled_hash)
    |> where_metadata_equals("readiness_status", "default_ready")
    |> order_by([event], desc: event.inserted_at, desc: event.id)
    |> limit(1)
    |> Repo.one()
  end

  defp record_seal(runtime_scope, workflow, version, summary) do
    Audit.create_event(%{
      tenant_id: runtime_scope.tenant_id,
      action: @audit_action,
      target_type: @target_type,
      target_id: version.public_id,
      metadata:
        summary
        |> Map.take([
          "workflow_public_id",
          "workflow_version_public_id",
          "assistant_public_id",
          "assignment_public_id",
          "environment",
          "rollout_scope",
          "graph_hash",
          "sidecar_hash",
          "compiled_hash",
          "gate_decision_public_id",
          "live_eval_run_public_id",
          "default_strategy",
          "default_selection"
        ])
        |> Map.merge(%{
          "workflow_key" => workflow.key,
          "readiness_status" => "default_ready",
          "readiness_seal" => "sealed"
        })
    })
  end

  defp ensure_preflight_ready(%{"preflight_status" => "ready"}), do: :ok
  defp ensure_preflight_ready(summary), do: {:error, {:default_not_ready, summary}}

  defp runtime_scope(%RuntimeScope{scope_type: "tenant"} = runtime_scope),
    do: {:ok, runtime_scope}

  defp runtime_scope(%RuntimeScope{}), do: {:error, :unsupported_scope}
  defp runtime_scope(%Scope{} = scope), do: RuntimeScope.from_tenant_scope(scope)
  defp runtime_scope(_owner_scope), do: {:error, :invalid_scope}

  defp ensure_default_scope(opts) do
    environment = option(opts, :environment, @environment)
    rollout_scope = option(opts, :rollout_scope, @rollout_scope)

    cond do
      environment == @environment and rollout_scope == @rollout_scope -> :ok
      environment == "production" -> {:error, :unsupported_environment}
      true -> {:error, :unsupported_default_scope}
    end
  end

  defp where_metadata_equals(query, key, value) when is_binary(value) and value != "" do
    where(query, [event], fragment("?->>? = ?", event.metadata, ^key, ^value))
  end

  defp where_metadata_equals(query, _key, _value), do: query

  defp option(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)

  defp option(%{} = opts, key, default),
    do: Map.get(opts, key, Map.get(opts, to_string(key), default))

  defp option(_opts, _key, default), do: default

  defp safe_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_reason(reason) when is_binary(reason), do: String.slice(reason, 0, 160)
  defp safe_reason(_reason), do: "default_blocked"

  defp iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp iso8601(%NaiveDateTime{} = datetime), do: NaiveDateTime.to_iso8601(datetime)
  defp iso8601(_datetime), do: nil

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
