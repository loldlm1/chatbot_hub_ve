defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryObservations do
  @moduledoc """
  Context-facing Phase 68 canary observation operations.

  This module keeps the large workflow context thin while preserving the same
  safety and tenant-only rollout boundaries.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.ObservationProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.RollbackTrigger
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @tenant_surface "storefront"
  @tenant_role "tenant_ecommerce"
  @phase68_observation_environment "staging"
  @phase68_observation_rollout_scope "assignment_canary"
  @phase69_default_rollout_scope "assignment_default"
  @phase68_canary_observation_action "runtime.agentic_workflow.canary_observation"
  @phase69_default_observation_action "runtime.agentic_workflow.default_observation"
  @phase68_rollback_review_action "runtime.agentic_workflow.rollback_trigger_review"

  def canary_observation_summary(owner_scope, workflow, version, opts \\ [])

  def canary_observation_summary(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    attrs = attrs_map(opts)
    projection_opts = phase68_observation_opts(attrs)
    surface = option(projection_opts, :assistant_surface, @tenant_surface)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, projection} <-
           ObservationProjection.build(
             Repo,
             owner_attrs,
             assistant,
             workflow,
             version,
             projection_opts
           ) do
      rollback_review = RollbackTrigger.evaluate(projection, projection_opts)
      {:ok, Map.put(projection, "rollback_review", rollback_review)}
    end
  end

  def canary_observation_summary(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def default_observation_summary(owner_scope, workflow, version, opts \\ []) do
    opts =
      opts
      |> attrs_map()
      |> Map.put_new(:environment, @phase68_observation_environment)
      |> Map.put_new(:rollout_scope, @phase69_default_rollout_scope)

    canary_observation_summary(owner_scope, workflow, version, opts)
  end

  def record_canary_observation(owner_scope, workflow, version, opts \\ [])

  def record_canary_observation(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         {:ok, summary} <- canary_observation_summary(owner_scope, workflow, version, opts) do
      Audit.create_event(%{
        tenant_id: owner_attrs.tenant_id,
        action: @phase68_canary_observation_action,
        target_type: "agentic_workflow_canary_observation",
        target_id: observation_target_id(summary),
        metadata: ObservationProjection.audit_metadata(summary)
      })
    end
  end

  def record_canary_observation(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def record_default_observation(owner_scope, workflow, version, opts \\ [])

  def record_default_observation(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         {:ok, summary} <- default_observation_summary(owner_scope, workflow, version, opts) do
      Audit.create_event(%{
        tenant_id: owner_attrs.tenant_id,
        action: @phase69_default_observation_action,
        target_type: "agentic_workflow_default_observation",
        target_id: observation_target_id(summary),
        metadata: ObservationProjection.audit_metadata(summary)
      })
    end
  end

  def record_default_observation(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def record_rollback_trigger_review(owner_scope, workflow, version, opts \\ [])

  def record_rollback_trigger_review(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         {:ok, summary} <- canary_observation_summary(owner_scope, workflow, version, opts) do
      Audit.create_event(%{
        tenant_id: owner_attrs.tenant_id,
        action: @phase68_rollback_review_action,
        target_type: "agentic_workflow_rollback_trigger_review",
        target_id: observation_target_id(summary),
        metadata: ObservationProjection.audit_metadata(summary)
      })
    end
  end

  def record_rollback_trigger_review(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  defp active_owner_assistant(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         @tenant_surface
       ) do
    case Repo.one(
           from assistant in Assistant,
             where:
               assistant.scope_type == "tenant" and assistant.tenant_id == ^tenant_id and
                 assistant.role == @tenant_role and assistant.status == "active",
             order_by: [desc: assistant.inserted_at, desc: assistant.id],
             limit: 1
         ) do
      %Assistant{} = assistant -> {:ok, assistant}
      nil -> {:error, :assistant_not_found}
    end
  end

  defp active_owner_assistant(_owner_attrs, _surface), do: {:error, :unsupported_surface}

  defp ensure_phase68_observation_owner(%{owner_scope_type: "tenant", tenant_id: tenant_id})
       when is_integer(tenant_id),
       do: :ok

  defp ensure_phase68_observation_owner(_owner_attrs), do: {:error, :unsupported_scope}

  defp ensure_workflow_owner(owner_attrs, %Workflow{} = workflow) do
    if owner_matches?(owner_attrs, workflow), do: :ok, else: {:error, :not_found}
  end

  defp ensure_workflow_active(%Workflow{status: "active"}), do: :ok
  defp ensure_workflow_active(%Workflow{}), do: {:error, :workflow_inactive}
  defp ensure_workflow_active(_workflow), do: {:error, :not_found}

  defp ensure_version_valid(%WorkflowVersion{validation_status: "valid"}), do: :ok
  defp ensure_version_valid(%WorkflowVersion{}), do: {:error, :invalid_version_status}
  defp ensure_version_valid(_version), do: {:error, :not_found}

  defp ensure_version_matches_workflow(
         %Workflow{id: workflow_id},
         %WorkflowVersion{agentic_workflow_id: workflow_id}
       )
       when is_integer(workflow_id),
       do: :ok

  defp ensure_version_matches_workflow(_workflow, _version), do: {:error, :not_found}

  defp owner_attrs(%Scope{} = scope) when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "tenant"} = scope)
       when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%Organization{} = organization) when is_integer(organization.id) do
    {:ok, %{owner_scope_type: "organization", tenant_id: nil, organization_id: organization.id}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "organization"} = scope)
       when is_integer(scope.organization_id) do
    {:ok,
     %{owner_scope_type: "organization", tenant_id: nil, organization_id: scope.organization_id}}
  end

  defp owner_attrs(_scope), do: {:error, :invalid_scope}

  defp owner_matches?(%{owner_scope_type: "tenant", tenant_id: tenant_id}, %Workflow{} = workflow) do
    workflow.owner_scope_type == "tenant" and workflow.tenant_id == tenant_id
  end

  defp owner_matches?(
         %{owner_scope_type: "organization", organization_id: organization_id},
         %Workflow{} = workflow
       ) do
    workflow.owner_scope_type == "organization" and workflow.organization_id == organization_id
  end

  defp owner_matches?(_owner_attrs, _workflow), do: false

  defp phase68_observation_opts(attrs) do
    config = option(attrs, :config, AdoptionPolicy.config())

    %{
      assistant_surface: normalized_observation_surface(attrs),
      environment:
        normalized_observation_option(attrs, :environment, @phase68_observation_environment),
      rollout_scope:
        normalized_observation_option(attrs, :rollout_scope, @phase68_observation_rollout_scope),
      min_canary_turns: phase68_min_canary_turns(attrs, config),
      min_default_turns: phase69_min_default_turns(attrs, config),
      max_observation_records:
        positive_integer(option(attrs, :max_observation_records, 500), 500),
      provider_error_threshold: positive_integer(option(attrs, :provider_error_threshold, 3), 3),
      schema_failure_threshold: positive_integer(option(attrs, :schema_failure_threshold, 1), 1)
    }
  end

  defp phase68_min_canary_turns(attrs, config) do
    attrs
    |> option(:min_canary_turns, option(config, :min_observed_turns, 10))
    |> positive_integer(10)
  end

  defp phase69_min_default_turns(attrs, config) do
    attrs
    |> option(:min_default_turns, option(config, :min_default_turns, 10))
    |> positive_integer(10)
  end

  defp normalized_observation_option(attrs, key, default) do
    case attrs |> option(key, default) |> normalize_string() do
      value when is_binary(value) and value != "" -> value
      _other -> default
    end
  end

  defp normalized_observation_surface(attrs) do
    attrs
    |> option(:assistant_surface, option(attrs, :surface, @tenant_surface))
    |> normalize_string()
    |> case do
      value when is_binary(value) and value != "" -> value
      _other -> @tenant_surface
    end
  end

  defp observation_target_id(summary) when is_map(summary) do
    summary["assignment_public_id"] || summary["workflow_version_public_id"]
  end

  defp observation_target_id(_summary), do: nil

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value

  defp positive_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> default
    end
  end

  defp positive_integer(_value, default), do: default

  defp attrs_map(%{} = attrs), do: attrs
  defp attrs_map(attrs) when is_list(attrs), do: Map.new(attrs)
  defp attrs_map(_attrs), do: %{}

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

  defp normalize_string(value) when is_binary(value), do: String.trim(value)

  defp normalize_string(value) when is_atom(value),
    do: value |> Atom.to_string() |> String.trim()

  defp normalize_string(_value), do: nil
end
