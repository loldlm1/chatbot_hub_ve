defmodule AgenticAssistantPlatformVe.AgenticWorkflows.DefaultStorefrontWorkflow do
  @moduledoc """
  Operator-facing default workflow provisioning for tenant storefront staging.

  This module keeps Phase 69 default adoption explicit and reversible. It does
  not authorize runtime adoption from browser input, model output, or raw
  tenant IDs.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Seeds

  @environment "staging"
  @rollout_scope "assignment_default"
  @surface "storefront"
  @source "phase69_default_storefront_workflow"

  def ensure(runtime_scope, opts \\ [])

  def ensure(%RuntimeScope{scope_type: "tenant"} = runtime_scope, opts) do
    opts = Keyword.new(opts)
    environment = option(opts, :environment, @environment)
    rollout_scope = option(opts, :rollout_scope, @rollout_scope)

    with :ok <- ensure_default_scope(environment, rollout_scope),
         {:ok, %{phase67_workflow_bootstrap: summary}} <-
           Seeds.phase67_workflow_bootstrap(
             tenant_public_id: runtime_scope.tenant_public_id,
             environment: environment,
             rollout_scope: rollout_scope,
             activate: option(opts, :activate, false) == true,
             verify_only: option(opts, :verify_only, false) == true
           ) do
      {:ok, Map.put(summary, :default_scope_status, "verified")}
    end
  end

  def ensure(%RuntimeScope{}, _opts), do: {:error, :unsupported_scope}
  def ensure(_runtime_scope, _opts), do: {:error, :invalid_scope}

  def disable(runtime_scope, opts \\ [])

  def disable(%RuntimeScope{scope_type: "tenant"} = runtime_scope, opts) do
    opts = Keyword.new(opts)
    environment = option(opts, :environment, @environment)
    rollout_scope = option(opts, :rollout_scope, @rollout_scope)

    with :ok <- ensure_default_scope(environment, rollout_scope),
         {:ok, %Assignment{} = assignment} <-
           AgenticWorkflows.disable_active_assignment(runtime_scope, @surface, environment,
             rollout_scope: rollout_scope,
             metadata: %{
               "source" => @source,
               "action" => "disable_default_assignment",
               "runtime_adoption_scope" => rollout_scope
             }
           ) do
      {:ok, disable_summary(runtime_scope, assignment, environment, rollout_scope)}
    end
  end

  def disable(%RuntimeScope{}, _opts), do: {:error, :unsupported_scope}
  def disable(_runtime_scope, _opts), do: {:error, :invalid_scope}

  defp disable_summary(runtime_scope, %Assignment{} = assignment, environment, rollout_scope) do
    assignment =
      AgenticAssistantPlatformVe.Repo.preload(assignment, [:workflow, :workflow_version])

    %{
      seed_contract: @source,
      tenant_public_id: runtime_scope.tenant_public_id,
      assistant_public_id: runtime_scope.assistant_public_id,
      workflow_key: assignment.workflow.key,
      workflow_public_id: assignment.workflow.public_id,
      workflow_version_public_id: assignment.workflow_version.public_id,
      assignment_public_id: assignment.public_id,
      assignment_status: assignment.status,
      environment: environment,
      rollout_scope: rollout_scope,
      graph_hash: assignment.workflow_version.graph_hash,
      sidecar_hash: assignment.workflow_version.sidecar_hash,
      compiled_hash: assignment.workflow_version.compiled_hash
    }
  end

  defp ensure_default_scope(@environment, @rollout_scope), do: :ok
  defp ensure_default_scope("production", _rollout_scope), do: {:error, :unsupported_environment}

  defp ensure_default_scope(_environment, _rollout_scope),
    do: {:error, :unsupported_default_scope}

  defp option(opts, key, default) do
    opts
    |> Keyword.get(key, default)
    |> normalize_string(default)
  end

  defp normalize_string(value, default) when is_binary(value) do
    case String.trim(value) do
      "" -> default
      trimmed -> trimmed
    end
  end

  defp normalize_string(value, _default), do: value
end
