defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver do
  @moduledoc """
  Fail-closed resolver for Phase 67 assignment-backed live runtime adoption.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerShape
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Audit.Event
  alias AgenticAssistantPlatformVe.Repo

  @workflow_contract "planned_tool_answer"
  @live_eval_suite_ref "workflow_eval.planned_tool_answer.live_provider_readiness_v1"
  @live_eval_runner "live_provider_readiness"
  @surface "storefront"
  @audit_action "runtime.agentic_workflow.adoption"
  @default_readiness_action "runtime.agentic_workflow.default_readiness"
  @default_readiness_target_type "agentic_workflow_default_readiness"

  def resolve(runtime_scope, opts \\ [])

  def resolve(%RuntimeScope{} = runtime_scope, opts) do
    config = option(opts, :config, AdoptionPolicy.config())
    surface = string_option(opts, :surface, @surface)
    environment = string_option(opts, :environment, AdoptionPolicy.default_environment(config))

    rollout_scope =
      string_option(opts, :rollout_scope, AdoptionPolicy.default_rollout_scope(config))

    workflow_contract = string_option(opts, :workflow_contract, @workflow_contract)

    policy_attrs = %{
      runtime_scope: runtime_scope,
      workflow_contract: workflow_contract,
      surface: surface,
      environment: environment,
      rollout_scope: rollout_scope
    }

    case AdoptionPolicy.evaluate(policy_attrs, config) do
      {:static_runtime, metadata} ->
        {:static, metadata}

      {:assignment_runtime_candidate, candidate_metadata} ->
        resolve_candidate(
          runtime_scope,
          surface,
          environment,
          rollout_scope,
          candidate_metadata,
          opts
        )
    end
  end

  def resolve(_runtime_scope, _opts),
    do: {:error, :invalid_scope, AdoptionMetadata.blocked(%{}, "invalid_scope")}

  defp resolve_candidate(
         runtime_scope,
         surface,
         environment,
         rollout_scope,
         candidate_metadata,
         opts
       ) do
    case Loader.load_active(runtime_scope, surface, environment, rollout_scope: rollout_scope) do
      {:ok, loaded} ->
        verify_loaded(
          runtime_scope,
          surface,
          environment,
          rollout_scope,
          loaded,
          opts,
          candidate_metadata
        )

      {:error, reason} ->
        block(runtime_scope, candidate_metadata, loader_reason(reason), opts)
    end
  end

  defp verify_loaded(
         runtime_scope,
         surface,
         environment,
         rollout_scope,
         loaded,
         opts,
         candidate_metadata
       ) do
    with :ok <- ensure_supported_workflow(loaded),
         :ok <- ensure_kill_switch_clear(runtime_scope, surface, environment, rollout_scope),
         {:ok, gate_summary} <-
           ensure_gate_passed(runtime_scope, surface, environment, rollout_scope, loaded),
         {:ok, live_eval_run} <-
           ensure_live_eval_passed(
             runtime_scope,
             surface,
             environment,
             rollout_scope,
             loaded,
             opts
           ),
         :ok <- ensure_default_readiness(runtime_scope, loaded, candidate_metadata, opts) do
      metadata =
        loaded
        |> AdoptionMetadata.selected(environment, rollout_scope, gate_summary)
        |> Map.merge(selection_metadata(candidate_metadata))
        |> Map.merge(live_eval_metadata(live_eval_run))
        |> AdoptionMetadata.project()

      maybe_audit(runtime_scope, metadata, opts)
      {:assignment, loaded, metadata}
    else
      {:error, reason} ->
        base_metadata =
          loaded
          |> AdoptionMetadata.selected(environment, rollout_scope, %{})
          |> Map.merge(selection_metadata(candidate_metadata))

        block(runtime_scope, base_metadata, reason, opts)
    end
  end

  defp ensure_supported_workflow(%{workflow: workflow, compiled_workflow: compiled_workflow}) do
    if workflow.key == @workflow_contract and PlannedToolAnswerShape.valid?(compiled_workflow) do
      :ok
    else
      {:error, :unsupported_workflow}
    end
  end

  defp ensure_kill_switch_clear(runtime_scope, surface, environment, rollout_scope) do
    status =
      AgenticWorkflows.activation_kill_switch_status(runtime_scope, surface, environment,
        rollout_scope: rollout_scope
      )

    if status["active"] == true, do: {:error, :killed}, else: :ok
  end

  defp ensure_gate_passed(runtime_scope, surface, environment, rollout_scope, loaded) do
    summary =
      AgenticWorkflows.gate_summary(runtime_scope, loaded.workflow, loaded.workflow_version,
        assistant_surface: surface,
        environment: environment,
        rollout_scope: rollout_scope
      )

    if summary["activation_allowed"] == true do
      {:ok, summary}
    else
      {:error, :failed_gate}
    end
  end

  defp ensure_live_eval_passed(runtime_scope, surface, environment, rollout_scope, loaded, opts) do
    if require_live_eval?(opts) do
      case AgenticWorkflows.latest_eval_run(
             runtime_scope,
             loaded.workflow,
             loaded.workflow_version,
             assistant_surface: surface,
             environment: environment,
             rollout_scope: rollout_scope,
             suite_ref: @live_eval_suite_ref,
             runner: @live_eval_runner,
             status: "completed"
           ) do
        %EvalRun{conclusion: "passed"} = eval_run ->
          ensure_live_eval_hashes(eval_run, loaded.workflow_version)

        %EvalRun{} ->
          {:error, :failed_live_eval}

        nil ->
          {:error, :missing_live_eval}
      end
    else
      {:ok, nil}
    end
  end

  defp ensure_live_eval_hashes(%EvalRun{} = eval_run, workflow_version) do
    if eval_run.graph_hash == workflow_version.graph_hash and
         eval_run.sidecar_hash == workflow_version.sidecar_hash and
         eval_run.compiled_hash == workflow_version.compiled_hash do
      {:ok, eval_run}
    else
      {:error, :stale_live_eval}
    end
  end

  defp require_live_eval?(opts) do
    config = option(opts, :config, AdoptionPolicy.config())
    option(config, :min_live_eval_required, true) != false
  end

  defp live_eval_metadata(nil), do: %{}

  defp live_eval_metadata(%EvalRun{} = eval_run) do
    %{"live_eval_run_public_id" => eval_run.public_id}
  end

  defp ensure_default_readiness(runtime_scope, loaded, candidate_metadata, opts) do
    if require_default_readiness?(candidate_metadata, opts) do
      if default_readiness_sealed?(runtime_scope, loaded) do
        :ok
      else
        {:error, :missing_default_readiness}
      end
    else
      :ok
    end
  end

  defp require_default_readiness?(metadata, opts) do
    metadata["default_selection"] == "selected" and
      metadata["rollout_scope"] == "assignment_default" and
      option(opts, :default_readiness_required, true) != false
  end

  defp default_readiness_sealed?(runtime_scope, loaded) do
    assignment = loaded.assignment
    version = loaded.workflow_version

    Event
    |> where([event], event.tenant_id == ^runtime_scope.tenant_id)
    |> where([event], event.action == ^@default_readiness_action)
    |> where([event], event.target_type == ^@default_readiness_target_type)
    |> where([event], event.target_id == ^version.public_id)
    |> where_metadata_equals("assignment_public_id", assignment.public_id)
    |> where_metadata_equals("workflow_version_public_id", version.public_id)
    |> where_metadata_equals("graph_hash", version.graph_hash)
    |> where_metadata_equals("sidecar_hash", version.sidecar_hash)
    |> where_metadata_equals("compiled_hash", version.compiled_hash)
    |> where_metadata_equals("readiness_status", "default_ready")
    |> limit(1)
    |> Repo.exists?()
  end

  defp selection_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.take(["canary_strategy", "canary_selection", "default_strategy", "default_selection"])
  end

  defp selection_metadata(_metadata), do: %{}

  defp block(%RuntimeScope{} = runtime_scope, base_metadata, reason, opts) do
    metadata = AdoptionMetadata.blocked(base_metadata, reason)
    maybe_audit(runtime_scope, metadata, opts)
    {:error, reason, metadata}
  end

  defp loader_reason(%CompileError{}), do: :compile_failed
  defp loader_reason(:not_found), do: :missing_assignment
  defp loader_reason(:invalid_version), do: :invalid_version
  defp loader_reason(:unsupported_surface), do: :unsupported_surface
  defp loader_reason(:invalid_scope), do: :invalid_scope
  defp loader_reason(_reason), do: :invalid_runtime_assignment

  defp maybe_audit(%RuntimeScope{} = runtime_scope, metadata, opts) do
    if option(opts, :audit, true) == false do
      :ok
    else
      Audit.create_event(%{
        tenant_id: runtime_scope.tenant_id,
        action: @audit_action,
        target_type: "agentic_workflow_runtime_adoption",
        target_id: runtime_scope.tenant_public_id || runtime_scope.assistant_public_id,
        metadata: metadata
      })

      :ok
    end
  end

  defp string_option(opts, key, default) do
    opts
    |> option(key, default)
    |> normalize_string(default)
  end

  defp normalize_string(value, _default) when is_binary(value), do: String.trim(value)

  defp normalize_string(value, _default) when is_atom(value),
    do: value |> Atom.to_string() |> String.trim()

  defp normalize_string(_value, default), do: default

  defp option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} ->
        value

      :error ->
        case List.keyfind(opts, to_string(key), 0) do
          {_key, value} -> value
          nil -> default
        end
    end
  end

  defp option(%{} = opts, key, default) do
    Map.get(opts, key, Map.get(opts, to_string(key), default))
  end

  defp option(_opts, _key, default), do: default

  defp where_metadata_equals(query, key, value) when is_binary(value) and value != "" do
    where(query, [event], fragment("?->>? = ?", event.metadata, ^key, ^value))
  end

  defp where_metadata_equals(query, _key, _value), do: query
end
