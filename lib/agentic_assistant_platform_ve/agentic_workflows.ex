defmodule AgenticAssistantPlatformVe.AgenticWorkflows do
  import Ecto.Query

  alias Ecto.Multi
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiff
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @default_list_limit 100
  @max_list_limit 500
  @tenant_surface "storefront"
  @tenant_role "tenant_ecommerce"
  @organization_surface "organization_catalog"
  @organization_role "organization_catalog"

  def create_workflow(owner_scope, attrs) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      attrs =
        attrs
        |> attrs_map()
        |> Map.merge(owner_attrs)

      %Workflow{}
      |> Workflow.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  def list_workflows(owner_scope, opts \\ []) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      Workflow
      |> scope_query(owner_attrs)
      |> filter_workflows(opts)
      |> order_by([workflow], asc: workflow.name, asc: workflow.id)
      |> limit(^bounded_limit(opts))
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def get_workflow(owner_scope, public_id) when is_binary(public_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      Workflow
      |> scope_query(owner_attrs)
      |> where([workflow], workflow.public_id == ^public_id)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def get_workflow(_owner_scope, _public_id), do: nil

  def update_workflow(owner_scope, %Workflow{} = workflow, attrs) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      workflow
      |> Workflow.update_changeset(attrs_map(attrs))
      |> Repo.update()
    end
  end

  def create_version(owner_scope, %Workflow{} = workflow, attrs) do
    attrs = attrs_map(attrs)

    multi =
      Multi.new()
      |> Multi.run(:owner, fn _repo, _changes -> owner_attrs(owner_scope) end)
      |> Multi.run(:workflow, fn repo, %{owner: owner_attrs} ->
        with %Workflow{} = locked_workflow <- lock_workflow(repo, workflow.id),
             :ok <- ensure_workflow_owner(owner_attrs, locked_workflow) do
          {:ok, locked_workflow}
        else
          nil -> {:error, :not_found}
          {:error, _reason} = error -> error
        end
      end)
      |> Multi.run(:version_number, fn repo, %{workflow: workflow} ->
        {:ok, next_version_number(repo, workflow)}
      end)
      |> Multi.run(:version, fn repo, %{workflow: workflow, version_number: version_number} ->
        attrs =
          attrs
          |> Map.delete(:version_number)
          |> Map.delete("version_number")
          |> Map.put(:agentic_workflow_id, workflow.id)
          |> Map.put(:version_number, version_number)

        %WorkflowVersion{}
        |> WorkflowVersion.create_changeset(attrs)
        |> repo.insert()
      end)

    case Repo.transaction(multi) do
      {:ok, %{version: version}} -> {:ok, version}
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  def validate_and_create_version(owner_scope, %Workflow{} = workflow, attrs) do
    attrs = attrs_map(attrs)

    validation_result =
      SourceBundleValidator.validate_result(source_bundle_attrs(workflow, attrs))

    persist_invalid? = truthy?(option(attrs, :persist_invalid, false))

    version_attrs =
      attrs
      |> Map.drop([:persist_invalid, "persist_invalid"])
      |> put_default_version_attrs(workflow, validation_result)
      |> Map.put(:validation_status, if(validation_result.valid?, do: "valid", else: "invalid"))
      |> Map.put(:validation_report_json, validation_result.report)
      |> Map.put(:schema_refs, validation_result.schema_refs)
      |> Map.put(:tool_grant_refs, validation_result.tool_grant_refs)
      |> Map.put(:context_memory_policy, validation_result.context_memory_policy)
      |> Map.put(:approval_policy, validation_result.approval_policy)

    if validation_result.valid? or persist_invalid? do
      create_version(owner_scope, workflow, version_attrs)
    else
      {:error, validation_result.report}
    end
  end

  def validate_source_bundle_preview(%Workflow{} = workflow, attrs, opts \\ []) do
    attrs = attrs_map(attrs)

    workflow
    |> source_bundle_attrs(attrs)
    |> SourceBundleValidator.validate_result(opts)
    |> safe_validation_preview()
  end

  def list_versions(owner_scope, %Workflow{} = workflow, opts \\ []) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      WorkflowVersion
      |> where([version], version.agentic_workflow_id == ^workflow.id)
      |> filter_versions(opts)
      |> order_by([version], desc: version.version_number, desc: version.id)
      |> limit(^bounded_limit(opts))
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def get_version(owner_scope, %Workflow{} = workflow, public_id) when is_binary(public_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      WorkflowVersion
      |> where([version], version.agentic_workflow_id == ^workflow.id)
      |> where([version], version.public_id == ^public_id)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def get_version(_owner_scope, %Workflow{}, _public_id), do: nil

  def diff_versions(owner_scope, %Workflow{} = workflow, base_public_id, compare_public_id)
      when is_binary(base_public_id) and is_binary(compare_public_id) do
    with %WorkflowVersion{} = base_version <-
           get_version(owner_scope, workflow, base_public_id),
         %WorkflowVersion{} = compare_version <-
           get_version(owner_scope, workflow, compare_public_id) do
      VersionDiff.compare_versions(base_version, compare_version)
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def diff_versions(_owner_scope, %Workflow{}, _base_public_id, _compare_public_id),
    do: {:error, :not_found}

  def list_simulation_scenarios(owner_scope, workflow, opts \\ [])

  def list_simulation_scenarios(owner_scope, %Workflow{} = workflow, opts) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow) do
      Simulation.list_scenarios(workflow, opts)
    else
      {:error, _reason} -> []
    end
  end

  def list_simulation_scenarios(_owner_scope, _workflow, _opts), do: []

  def simulate_version(owner_scope, workflow, version, scenario_id, opts \\ [])

  def simulate_version(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        scenario_id,
        opts
      )
      when is_binary(scenario_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.simulate(workflow, version, scenario_id, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def simulate_version(_owner_scope, _workflow, _version, _scenario_id, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def replay_simulation_trace(owner_scope, workflow, version, metadata, opts \\ [])

  def replay_simulation_trace(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        metadata,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.replay(workflow, version, metadata, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def replay_simulation_trace(_owner_scope, _workflow, _version, _metadata, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def latest_trace_replay_metadata(owner_scope, workflow, version, opts \\ [])

  def latest_trace_replay_metadata(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.historical_metadata(workflow, version, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def latest_trace_replay_metadata(_owner_scope, _workflow, _version, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def active_assignment_summary(owner_scope, surface, environment \\ "development", opts \\ []) do
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         %Assignment{} = assignment <-
           active_assignment_query(owner_attrs, assistant.id, surface, environment, rollout_scope)
           |> preload([:workflow, :workflow_version, :assistant])
           |> Repo.one() do
      {:ok, assignment}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def activate_version(
        %RuntimeScope{} = runtime_scope,
        %WorkflowVersion{} = version,
        surface,
        opts \\ []
      ) do
    do_activate_version(
      runtime_scope,
      version,
      surface,
      opts,
      option(opts, :activation_reason, "manual")
    )
  end

  def resolve_active_version(runtime_scope, surface, environment, opts \\ [])

  def resolve_active_version(%RuntimeScope{} = runtime_scope, surface, environment, opts) do
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))

    with :ok <- validate_runtime_surface(runtime_scope, surface),
         {:ok, _assistant} <- verify_runtime_scope(runtime_scope),
         {:ok, owner_attrs} <- owner_attrs(runtime_scope),
         %Assignment{} = assignment <-
           active_assignment_query(
             owner_attrs,
             runtime_scope.assistant_id,
             surface,
             environment,
             rollout_scope
           )
           |> preload([:workflow, :workflow_version, :assistant])
           |> Repo.one(),
         :ok <- ensure_resolved_assignment_active(assignment) do
      {:ok, assignment}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def resolve_active_version(_runtime_scope, _surface, _environment, _opts),
    do: {:error, :invalid_scope}

  def rollback_to_version(runtime_scope, version, surface, opts \\ [])

  def rollback_to_version(
        %RuntimeScope{} = runtime_scope,
        %WorkflowVersion{} = version,
        surface,
        opts
      ) do
    do_activate_version(runtime_scope, version, surface, opts, "rollback")
  end

  def rollback_to_version(_runtime_scope, _version, _surface, _opts), do: {:error, :invalid_scope}

  defp do_activate_version(
         %RuntimeScope{} = runtime_scope,
         %WorkflowVersion{} = version,
         surface,
         opts,
         reason
       ) do
    surface = normalize_string(surface)
    environment = normalize_string(option(opts, :environment, "development"))
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))
    metadata = option(opts, :metadata, %{})
    activated_by_id = option(opts, :activated_by_id, nil)
    activated_at = option(opts, :activated_at, DateTime.utc_now(:second))
    reason = normalize_string(reason)

    multi =
      Multi.new()
      |> Multi.run(:surface, fn _repo, _changes ->
        with :ok <- validate_runtime_surface(runtime_scope, surface) do
          {:ok, surface}
        end
      end)
      |> Multi.run(:assistant, fn _repo, _changes -> verify_runtime_scope(runtime_scope) end)
      |> Multi.run(:owner, fn _repo, _changes -> owner_attrs(runtime_scope) end)
      |> Multi.run(:version, fn repo, %{owner: owner_attrs} ->
        fetch_activatable_version(repo, owner_attrs, version.id)
      end)
      |> Multi.run(:current_assignment, fn repo, %{owner: owner_attrs} ->
        assignment =
          owner_attrs
          |> active_assignment_query(
            runtime_scope.assistant_id,
            surface,
            environment,
            rollout_scope
          )
          |> lock("FOR UPDATE")
          |> repo.one()

        {:ok, assignment}
      end)
      |> Multi.run(:replace_current, fn repo, changes ->
        case changes.current_assignment do
          nil ->
            {:ok, nil}

          assignment ->
            assignment
            |> Assignment.replace_changeset(%{
              status: "replaced",
              deactivated_at: activated_at,
              metadata: assignment.metadata || %{}
            })
            |> repo.update()
        end
      end)
      |> Multi.run(:assignment, fn repo, %{owner: owner_attrs, version: version} ->
        attrs =
          owner_attrs
          |> Map.merge(%{
            assistant_id: runtime_scope.assistant_id,
            agentic_workflow_id: version.agentic_workflow_id,
            agentic_workflow_version_id: version.id,
            assistant_surface: surface,
            environment: environment,
            rollout_scope: rollout_scope,
            status: "active",
            activation_reason: reason,
            activated_by_id: activated_by_id,
            activated_at: activated_at,
            metadata: metadata
          })

        %Assignment{}
        |> Assignment.create_changeset(attrs)
        |> repo.insert()
      end)
      |> Multi.run(:link_replacement, fn repo, changes ->
        case changes.replace_current do
          nil ->
            {:ok, changes.assignment}

          replaced ->
            replaced
            |> Assignment.replace_changeset(%{
              status: "replaced",
              deactivated_at: replaced.deactivated_at,
              replaced_by_assignment_id: changes.assignment.id,
              metadata: replaced.metadata || %{}
            })
            |> repo.update()
        end
      end)

    case Repo.transaction(multi) do
      {:ok, %{assignment: assignment}} ->
        {:ok, Repo.preload(assignment, [:workflow, :workflow_version, :assistant])}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp active_assignment_query(owner_attrs, assistant_id, surface, environment, rollout_scope) do
    Assignment
    |> scope_query(owner_attrs)
    |> where(
      [assignment],
      assignment.assistant_id == ^assistant_id and
        assignment.assistant_surface == ^surface and
        assignment.environment == ^environment and
        assignment.rollout_scope == ^rollout_scope and
        assignment.status == "active"
    )
  end

  defp fetch_activatable_version(repo, owner_attrs, version_id) when is_integer(version_id) do
    version =
      WorkflowVersion
      |> where([version], version.id == ^version_id)
      |> preload(:workflow)
      |> repo.one()

    with %WorkflowVersion{} = version <- version,
         %Workflow{} = workflow <- version.workflow,
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_valid(version) do
      {:ok, version}
    else
      nil -> {:error, :not_found}
      %Ecto.Association.NotLoaded{} -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp fetch_activatable_version(_repo, _owner_attrs, _version_id), do: {:error, :not_found}

  defp ensure_resolved_assignment_active(%Assignment{} = assignment) do
    with :ok <- ensure_workflow_active(assignment.workflow),
         :ok <- ensure_version_valid(assignment.workflow_version),
         :ok <- ensure_assistant_active(assignment.assistant) do
      :ok
    end
  end

  defp verify_runtime_scope(%RuntimeScope{} = runtime_scope) do
    with %Assistant{} = assistant <- Repo.get(Assistant, runtime_scope.assistant_id),
         :ok <- ensure_assistant_matches_runtime_scope(assistant, runtime_scope),
         :ok <- ensure_assistant_active(assistant),
         :ok <- ensure_runtime_owner_active(runtime_scope) do
      {:ok, assistant}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "tenant"} = assistant,
         %RuntimeScope{scope_type: "tenant"} = runtime_scope
       ) do
    if assistant.tenant_id == runtime_scope.tenant_id and
         assistant.role == runtime_scope.role and
         assistant.role == @tenant_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "organization"} = assistant,
         %RuntimeScope{scope_type: "organization"} = runtime_scope
       ) do
    if assistant.organization_id == runtime_scope.organization_id and
         assistant.role == runtime_scope.role and
         assistant.role == @organization_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(_assistant, _runtime_scope),
    do: {:error, :not_found}

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "tenant"} = runtime_scope) do
    case Repo.get(Tenant, runtime_scope.tenant_id) do
      %Tenant{status: "active"} -> :ok
      %Tenant{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "organization"} = runtime_scope) do
    case Repo.get(Organization, runtime_scope.organization_id) do
      %Organization{status: "active"} -> :ok
      %Organization{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(_runtime_scope), do: {:error, :invalid_scope}

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "tenant", role: @tenant_role},
         @tenant_surface
       ),
       do: :ok

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "organization", role: @organization_role},
         @organization_surface
       ),
       do: :ok

  defp validate_runtime_surface(%RuntimeScope{}, _surface), do: {:error, :unsupported_surface}

  defp active_owner_assistant(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         @tenant_surface
       ) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "tenant" and assistant.tenant_id == ^tenant_id and
        assistant.role == @tenant_role and assistant.status == "active"
    )
    |> Repo.one()
    |> case do
      %Assistant{} = assistant -> {:ok, assistant}
      nil -> {:error, :assistant_not_found}
    end
  end

  defp active_owner_assistant(
         %{owner_scope_type: "organization", organization_id: organization_id},
         @organization_surface
       ) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "organization" and
        assistant.organization_id == ^organization_id and
        assistant.role == @organization_role and assistant.status == "active"
    )
    |> Repo.one()
    |> case do
      %Assistant{} = assistant -> {:ok, assistant}
      nil -> {:error, :assistant_not_found}
    end
  end

  defp active_owner_assistant(_owner_attrs, _surface), do: {:error, :unsupported_surface}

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

  defp ensure_assistant_active(%Assistant{status: "active"}), do: :ok
  defp ensure_assistant_active(%Assistant{}), do: {:error, :assistant_inactive}
  defp ensure_assistant_active(_assistant), do: {:error, :not_found}

  defp owner_attrs(%Scope{} = scope) when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%Organization{} = organization) when is_integer(organization.id) do
    {:ok, %{owner_scope_type: "organization", tenant_id: nil, organization_id: organization.id}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "tenant"} = scope)
       when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "organization"} = scope)
       when is_integer(scope.organization_id) do
    {:ok,
     %{owner_scope_type: "organization", tenant_id: nil, organization_id: scope.organization_id}}
  end

  defp owner_attrs(_scope), do: {:error, :invalid_scope}

  defp owner_matches?(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         %Workflow{owner_scope_type: "tenant", tenant_id: tenant_id}
       ),
       do: true

  defp owner_matches?(
         %{owner_scope_type: "organization", organization_id: organization_id},
         %Workflow{owner_scope_type: "organization", organization_id: organization_id}
       ),
       do: true

  defp owner_matches?(_owner_attrs, _workflow), do: false

  defp scope_query(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(query, [record], record.owner_scope_type == "tenant" and record.tenant_id == ^tenant_id)
  end

  defp scope_query(query, %{owner_scope_type: "organization", organization_id: organization_id}) do
    where(
      query,
      [record],
      record.owner_scope_type == "organization" and record.organization_id == ^organization_id
    )
  end

  defp lock_workflow(repo, workflow_id) when is_integer(workflow_id) do
    Workflow
    |> where([workflow], workflow.id == ^workflow_id)
    |> lock("FOR UPDATE")
    |> repo.one()
  end

  defp lock_workflow(_repo, _workflow_id), do: nil

  defp next_version_number(repo, %Workflow{} = workflow) do
    WorkflowVersion
    |> where([version], version.agentic_workflow_id == ^workflow.id)
    |> select([version], coalesce(max(version.version_number), 0))
    |> repo.one()
    |> Kernel.+(1)
  end

  defp filter_workflows(query, opts) do
    Enum.reduce(opts_list(opts), query, fn
      {:status, status}, query when is_binary(status) ->
        where(query, [workflow], workflow.status == ^status)

      {"status", status}, query when is_binary(status) ->
        where(query, [workflow], workflow.status == ^status)

      {:key, key}, query when is_binary(key) ->
        where(query, [workflow], workflow.key == ^key)

      {"key", key}, query when is_binary(key) ->
        where(query, [workflow], workflow.key == ^key)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_versions(query, opts) do
    Enum.reduce(opts_list(opts), query, fn
      {:validation_status, status}, query when is_binary(status) ->
        where(query, [version], version.validation_status == ^status)

      {"validation_status", status}, query when is_binary(status) ->
        where(query, [version], version.validation_status == ^status)

      {_key, _value}, query ->
        query
    end)
  end

  defp bounded_limit(opts) do
    opts
    |> option(:limit, @default_list_limit)
    |> clamp_limit()
  end

  defp clamp_limit(limit) when is_integer(limit) and limit > 0 and limit <= @max_list_limit,
    do: limit

  defp clamp_limit(limit) when is_integer(limit) and limit > @max_list_limit, do: @max_list_limit
  defp clamp_limit(_limit), do: @default_list_limit

  defp option(opts, key, default) when is_list(opts) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp option(%{} = opts, key, default) do
    Map.get(opts, key, Map.get(opts, to_string(key), default))
  end

  defp option(_opts, _key, default), do: default

  defp opts_list(opts) when is_list(opts), do: opts
  defp opts_list(%{} = opts), do: Map.to_list(opts)
  defp opts_list(_opts), do: []

  defp attrs_map(nil), do: %{}
  defp attrs_map(attrs), do: Map.new(attrs)

  defp source_bundle_attrs(%Workflow{} = workflow, attrs) do
    %{
      workflow_key: workflow.key,
      mermaid_source: option(attrs, :mermaid_source, nil),
      sidecar_json: option(attrs, :sidecar_json, %{}),
      compiled_workflow_json: option(attrs, :compiled_workflow_json, %{})
    }
  end

  defp put_default_version_attrs(attrs, %Workflow{} = workflow, validation_result) do
    mermaid_source = option(attrs, :mermaid_source, "")
    sidecar_json = option(attrs, :sidecar_json, %{})
    compiled_workflow_json = option(attrs, :compiled_workflow_json, %{})
    compiler = safe_map(Map.get(compiled_workflow_json, "compiler", %{}))

    attrs
    |> put_default_attr(:source_manifest, source_manifest(workflow, validation_result.report))
    |> put_default_attr(:graph_hash, hash_value(mermaid_source))
    |> put_default_attr(:sidecar_hash, hash_value(sidecar_json))
    |> put_default_attr(:compiled_hash, hash_value(compiled_workflow_json))
    |> put_default_attr(:hash_status, "computed")
    |> put_default_attr(:prompt_refs, prompt_refs(sidecar_json, compiled_workflow_json))
    |> put_default_attr(
      :model_route_policy,
      safe_map(Map.get(compiled_workflow_json, "model_route_policy"))
    )
    |> put_default_attr(
      :retry_timeout_budget_policy,
      safe_map(Map.get(compiled_workflow_json, "execution"))
    )
    |> put_default_attr(:compiler_name, Map.get(compiler, "name", "phase_64_admin_builder"))
    |> put_default_attr(:compiler_version, Map.get(compiler, "version", "phase_64"))
    |> put_default_attr(
      :compiler_contract_version,
      Map.get(compiler, "contract_version", "phase_64")
    )
    |> put_default_attr(:metadata, %{})
  end

  defp put_default_attr(attrs, key, value) do
    if has_option?(attrs, key), do: attrs, else: Map.put(attrs, key, value)
  end

  defp has_option?(attrs, key) do
    Map.has_key?(attrs, key) or Map.has_key?(attrs, to_string(key))
  end

  defp source_manifest(%Workflow{} = workflow, %{"source_bundle" => source_bundle}) do
    source_bundle
    |> safe_map()
    |> Map.put_new("workflow_key", workflow.key)
  end

  defp source_manifest(%Workflow{} = workflow, _report), do: %{"workflow_key" => workflow.key}

  defp prompt_refs(%{"agents" => agents}, _compiled) when is_list(agents) do
    items =
      agents
      |> Enum.flat_map(fn
        %{"prompt_ref" => %{} = ref} -> [safe_map(ref)]
        %{"prompt_refs" => refs} when is_list(refs) -> Enum.map(refs, &safe_map/1)
        _agent -> []
      end)

    %{"items" => items}
  end

  defp prompt_refs(_sidecar, %{"prompt_refs" => %{"items" => items}}) when is_list(items),
    do: %{"items" => Enum.map(items, &safe_map/1)}

  defp prompt_refs(_sidecar, _compiled), do: %{"items" => []}

  defp safe_validation_preview(validation_result) do
    %{
      valid?: validation_result.valid?,
      report: validation_result.report,
      schema_refs: validation_result.schema_refs,
      tool_grant_refs: validation_result.tool_grant_refs,
      context_memory_policy: validation_result.context_memory_policy,
      approval_policy: validation_result.approval_policy
    }
  end

  defp hash_value(value) when is_binary(value), do: do_hash(value)

  defp hash_value(value) do
    value
    |> Jason.encode!()
    |> do_hash()
  end

  defp do_hash(value) do
    :crypto.hash(:sha256, value)
    |> Base.encode16(case: :lower)
  end

  defp safe_map(%{} = value), do: value
  defp safe_map(_value), do: %{}

  defp normalize_string(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_string(value) when is_binary(value), do: String.trim(value)
  defp normalize_string(value), do: value

  defp truthy?(value) when is_boolean(value), do: value
  defp truthy?(_value), do: false
end
