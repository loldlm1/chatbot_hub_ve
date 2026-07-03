defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.TenantLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.Components
  import AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.ReadinessComponents
  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.SourceBundleForm
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @surface "storefront"
  @environment "development"
  @rollout_scope "default"
  @phase68_environment "staging"
  @phase68_rollout_scope "assignment_canary"
  @phase69_environment "staging"
  @phase69_rollout_scope "assignment_default"
  @mermaid_upload_size 200_000
  @json_upload_size 1_000_000

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    {:ok,
     socket
     |> assign(:page_title, "Agentic workflows")
     |> assign(:tenant, tenant)
     |> assign(:scope, scope)
     |> assign(:owner_label, "#{tenant.name} storefront")
     |> assign(:owner_path, ~p"/admin/tenants/#{tenant.id}/workflows")
     |> assign(:surface, @surface)
     |> assign(:environment, @environment)
     |> assign(:rollout_scope, @rollout_scope)
     |> assign(:source_bundle_form, SourceBundleForm.form(SourceBundleForm.initial_attrs(nil)))
     |> assign(:source_bundle_form_error, nil)
     |> assign(:validation_preview, nil)
     |> assign(:pending_assignment_action, nil)
     |> assign(:pending_kill_switch_action, nil)
     |> allow_source_uploads()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, load_builder(socket, params)}
  end

  @impl true
  def handle_event("validate_source_bundle_form", %{"source_bundle" => params}, socket) do
    {:noreply,
     socket
     |> assign(:source_bundle_form, SourceBundleForm.form(params))
     |> assign(:source_bundle_form_error, nil)}
  end

  def handle_event("validate_source_bundle", %{"intent" => "create_version"} = params, socket) do
    {:noreply, create_version_snapshot(socket, params["source_bundle"] || %{})}
  end

  def handle_event("validate_source_bundle", %{"source_bundle" => params}, socket) do
    {:noreply, validate_source_bundle(socket, params)}
  end

  def handle_event("cancel-upload", %{"upload" => upload, "ref" => ref}, socket) do
    upload_name = upload_name(upload)

    if upload_name do
      {:noreply, cancel_upload(socket, upload_name, ref)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("select_diff_versions", params, socket) do
    query =
      %{
        "workflow" => params["workflow"],
        "version" => params["version"],
        "base_version" => params["base_version"],
        "compare_version" => params["compare_version"],
        "scenario" => params["scenario"] || socket.assigns.selected_simulation_scenario_id
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()
      |> URI.encode_query()

    path =
      case query do
        "" -> socket.assigns.owner_path
        query -> "#{socket.assigns.owner_path}?#{query}"
      end

    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("select_simulation_scenario", %{"scenario_id" => scenario_id}, socket) do
    {:noreply, push_patch(socket, to: builder_path(socket, %{"scenario" => scenario_id}))}
  end

  def handle_event("run_simulation", params, socket) do
    scenario_id = params["scenario_id"] || socket.assigns.selected_simulation_scenario_id
    {:noreply, run_simulation(socket, scenario_id)}
  end

  def handle_event("replay_simulation_trace", _params, socket) do
    {:noreply, replay_simulation_trace(socket)}
  end

  def handle_event("load_historical_trace_replay", _params, socket) do
    {:noreply, load_historical_trace_replay(socket)}
  end

  def handle_event("run_required_eval", _params, socket) do
    {:noreply, run_required_eval(socket)}
  end

  def handle_event("confirm_assignment_action", %{"action" => action}, socket)
      when action in ["activate", "rollback"] do
    if assignment_action_available?(socket, action) do
      {:noreply, assign(socket, :pending_assignment_action, action)}
    else
      {:noreply, put_flash(socket, :error, assignment_action_blocked_message(action))}
    end
  end

  def handle_event("cancel_assignment_action", _params, socket) do
    {:noreply, assign(socket, :pending_assignment_action, nil)}
  end

  def handle_event("confirm_kill_switch_action", %{"action" => action}, socket)
      when action in ["set", "clear"] do
    {:noreply, assign(socket, :pending_kill_switch_action, action)}
  end

  def handle_event("cancel_kill_switch_action", _params, socket) do
    {:noreply, assign(socket, :pending_kill_switch_action, nil)}
  end

  def handle_event("set_activation_kill_switch", _params, socket) do
    {:noreply, set_activation_kill_switch(socket)}
  end

  def handle_event("clear_activation_kill_switch", _params, socket) do
    {:noreply, clear_activation_kill_switch(socket)}
  end

  def handle_event("activate_version", _params, socket) do
    {:noreply, run_assignment_action(socket, "activate")}
  end

  def handle_event("rollback_version", _params, socket) do
    {:noreply, run_assignment_action(socket, "rollback")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      tenant_workspace={@tenant_workspace}
      section={:admin}
    >
      <.page_header
        title="Agentic workflows"
        subtitle={"#{@tenant.name} · storefront workflow definitions, immutable versions, and assignments"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      >
        <:metadata>
          <.status value={@tenant.status} compact />
          <span class="text-base-content/60">
            Tenant scope is fixed by this workspace
          </span>
        </:metadata>
      </.page_header>

      <div class="mt-6 space-y-6">
        <.assignment_summary
          owner_label={@owner_label}
          surface={@surface}
          environment={@environment}
          rollout_scope={@rollout_scope}
          assignment={@active_assignment}
          assignment_error={@assignment_error}
        />

        <.builder_metrics
          workflow_count={length(@workflows)}
          version_count={length(@versions)}
          valid_version_count={@valid_version_count}
          active_assignment?={not is_nil(@active_assignment)}
        />

        <div class="grid gap-6 2xl:grid-cols-[minmax(0,1.25fr)_minmax(22rem,0.75fr)]">
          <.source_bundle_form
            form={@source_bundle_form}
            uploads={@uploads}
            selected_workflow={@selected_workflow}
            validation_preview={@validation_preview}
            form_error={@source_bundle_form_error}
          />
          <.validation_preview preview={@validation_preview} />
        </div>

        <div class="grid gap-6 xl:grid-cols-[minmax(0,0.8fr)_minmax(0,1fr)_minmax(0,1fr)]">
          <.workflow_list
            workflows={@workflows}
            selected_workflow={@selected_workflow}
            owner_path={@owner_path}
          />
          <.version_list
            versions={@versions}
            selected_version={@selected_version}
            selected_workflow={@selected_workflow}
            owner_path={@owner_path}
          />
          <.version_summary version={@selected_version} />
        </div>

        <.version_diff_review
          versions={@versions}
          selected_workflow={@selected_workflow}
          selected_version={@selected_version}
          base_version={@diff_base_version}
          compare_version={@diff_compare_version}
          selected_scenario_id={@selected_simulation_scenario_id}
          diff={@version_diff}
          diff_error={@version_diff_error}
        />

        <.simulation_playground
          selected_workflow={@selected_workflow}
          selected_version={@selected_version}
          scenarios={@simulation_scenarios}
          selected_scenario_id={@selected_simulation_scenario_id}
          simulation_result={@simulation_result}
          trace_replay_result={@trace_replay_result}
        />

        <.eval_gate_panel selected_version={@selected_version} gate_summary={@gate_summary} />

        <.kill_switch_panel
          kill_switch_status={@kill_switch_status}
          pending_action={@pending_kill_switch_action}
        />

        <.canary_readiness_panel
          selected_version={@selected_version}
          readiness={@canary_readiness}
          error={@canary_readiness_error}
        />

        <.default_readiness_panel
          selected_version={@selected_version}
          readiness={@default_readiness}
          error={@default_readiness_error}
        />

        <.assignment_action_panel
          selected_version={@selected_version}
          active_assignment={@active_assignment}
          gate_summary={@gate_summary}
          surface={@surface}
          environment={@environment}
          rollout_scope={@rollout_scope}
          pending_action={@pending_assignment_action}
        />

        <.workflow_projection_preview projection={@workflow_projection} />
      </div>
    </Layouts.app>
    """
  end

  defp validate_source_bundle(socket, params) do
    with {:ok, workflow_attrs, version_attrs, form_attrs} <- source_bundle_attrs(socket, params) do
      workflow = socket.assigns.selected_workflow || preview_workflow(workflow_attrs)
      preview = AgenticWorkflows.validate_source_bundle_preview(workflow, version_attrs)
      form_attrs = maybe_clear_source_text(form_attrs, preview)

      record_validation(socket, workflow, preview)

      socket
      |> assign(:source_bundle_form, SourceBundleForm.form(form_attrs))
      |> assign(:source_bundle_form_error, nil)
      |> assign(:validation_preview, preview)
      |> maybe_put_unsafe_flash(preview)
    else
      {:error, message, form_attrs} ->
        socket
        |> assign(:source_bundle_form, SourceBundleForm.form(form_attrs))
        |> assign(:source_bundle_form_error, message)
    end
  end

  defp create_version_snapshot(socket, params) do
    with {:ok, workflow_attrs, version_attrs, form_attrs} <- source_bundle_attrs(socket, params),
         {:ok, workflow} <- selected_or_created_workflow(socket, workflow_attrs),
         version_attrs <-
           Map.put(version_attrs, :created_by_id, socket.assigns.current_operator.id),
         {:ok, version} <-
           AgenticWorkflows.validate_and_create_version(
             socket.assigns.scope,
             workflow,
             version_attrs
           ) do
      preview = AgenticWorkflows.validate_source_bundle_preview(workflow, version_attrs)
      record_version_created(socket, workflow, version, preview)

      socket
      |> assign(:source_bundle_form, SourceBundleForm.form(form_attrs))
      |> assign(:source_bundle_form_error, nil)
      |> assign(:validation_preview, preview)
      |> put_flash(:info, "Workflow version snapshot created.")
      |> push_patch(
        to:
          "#{socket.assigns.owner_path}?workflow=#{workflow.public_id}&version=#{version.public_id}"
      )
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        socket
        |> assign(:source_bundle_form_error, changeset_error(changeset))
        |> put_flash(:error, "Workflow version snapshot could not be created.")

      {:error, %{} = report} ->
        preview = %{valid?: false, report: report}

        socket
        |> assign(:validation_preview, preview)
        |> assign(:source_bundle_form_error, "Source bundle validation failed.")
        |> maybe_put_unsafe_flash(preview)

      {:error, message, form_attrs} ->
        socket
        |> assign(:source_bundle_form, SourceBundleForm.form(form_attrs))
        |> assign(:source_bundle_form_error, message)
    end
  end

  defp load_builder(socket, params) do
    workflows = AgenticWorkflows.list_workflows(socket.assigns.scope)
    selected_workflow = selected_workflow(workflows, params["workflow"])
    versions = versions(socket.assigns.scope, selected_workflow)
    selected_version = selected_version(versions, params["version"])

    {diff_base_version, diff_compare_version, selection_error} =
      diff_selection(versions, selected_version, params)

    {version_diff, version_diff_error} =
      version_diff(
        socket.assigns.scope,
        selected_workflow,
        diff_base_version,
        diff_compare_version,
        selection_error
      )

    {active_assignment, assignment_error} = active_assignment(socket.assigns.scope)
    simulation_scenarios = simulation_scenarios(socket.assigns.scope, selected_workflow)
    gate_summary = gate_summary(socket.assigns.scope, selected_workflow, selected_version)
    kill_switch_status = kill_switch_status(socket.assigns.scope)

    {canary_readiness, canary_readiness_error} =
      canary_readiness(socket.assigns.scope, selected_workflow, selected_version)

    {default_readiness, default_readiness_error} =
      default_readiness(socket.assigns.scope, selected_workflow, selected_version)

    selected_simulation_scenario_id =
      selected_simulation_scenario_id(simulation_scenarios, params["scenario"])

    socket
    |> assign(:workflows, workflows)
    |> assign(:selected_workflow, selected_workflow)
    |> assign(:versions, versions)
    |> assign(:selected_version, selected_version)
    |> assign(:workflow_projection, WorkflowProjection.from_version(selected_version))
    |> assign(:diff_base_version, diff_base_version)
    |> assign(:diff_compare_version, diff_compare_version)
    |> assign(:version_diff, version_diff)
    |> assign(:version_diff_error, version_diff_error)
    |> assign(:valid_version_count, Enum.count(versions, &(&1.validation_status == "valid")))
    |> assign(:active_assignment, active_assignment)
    |> assign(:assignment_error, assignment_error)
    |> assign(:gate_summary, gate_summary)
    |> assign(:kill_switch_status, kill_switch_status)
    |> assign(:canary_readiness, canary_readiness)
    |> assign(:canary_readiness_error, canary_readiness_error)
    |> assign(:default_readiness, default_readiness)
    |> assign(:default_readiness_error, default_readiness_error)
    |> assign(:simulation_scenarios, simulation_scenarios)
    |> assign(:selected_simulation_scenario_id, selected_simulation_scenario_id)
    |> assign(:simulation_result, nil)
    |> assign(:trace_replay_result, nil)
  end

  defp selected_workflow([], _public_id), do: nil

  defp selected_workflow(workflows, public_id) when is_binary(public_id) and public_id != "" do
    Enum.find(workflows, &(&1.public_id == public_id)) || List.first(workflows)
  end

  defp selected_workflow(workflows, _public_id), do: List.first(workflows)

  defp versions(_scope, nil), do: []
  defp versions(scope, workflow), do: AgenticWorkflows.list_versions(scope, workflow)

  defp selected_version([], _public_id), do: nil

  defp selected_version(versions, public_id) when is_binary(public_id) and public_id != "" do
    Enum.find(versions, &(&1.public_id == public_id)) || List.first(versions)
  end

  defp selected_version(versions, _public_id), do: List.first(versions)

  defp diff_selection([], _selected_version, _params), do: {nil, nil, nil}

  defp diff_selection(versions, selected_version, params) do
    base_public_id = params["base_version"]
    compare_public_id = params["compare_version"]

    base_version =
      selected_diff_version(
        versions,
        base_public_id,
        default_base_version(versions, selected_version)
      )

    compare_version =
      selected_diff_version(versions, compare_public_id, selected_version || List.first(versions))

    error =
      cond do
        present?(base_public_id) and is_nil(base_version) ->
          "Selected base version is unavailable for this workflow."

        present?(compare_public_id) and is_nil(compare_version) ->
          "Selected comparison version is unavailable for this workflow."

        true ->
          nil
      end

    {base_version, compare_version, error}
  end

  defp selected_diff_version(versions, public_id, default) do
    if present?(public_id), do: Enum.find(versions, &(&1.public_id == public_id)), else: default
  end

  defp default_base_version([], _selected_version), do: nil

  defp default_base_version(versions, nil), do: List.first(versions)

  defp default_base_version(versions, selected_version) do
    Enum.find(versions, &(&1.id != selected_version.id)) || selected_version
  end

  defp version_diff(_scope, _workflow, _base_version, _compare_version, error)
       when is_binary(error),
       do: {nil, error}

  defp version_diff(_scope, nil, _base_version, _compare_version, _error), do: {nil, nil}
  defp version_diff(_scope, _workflow, nil, _compare_version, _error), do: {nil, nil}
  defp version_diff(_scope, _workflow, _base_version, nil, _error), do: {nil, nil}

  defp version_diff(scope, workflow, base_version, compare_version, _error) do
    case AgenticWorkflows.diff_versions(
           scope,
           workflow,
           base_version.public_id,
           compare_version.public_id
         ) do
      {:ok, diff} -> {diff, nil}
      {:error, _reason} -> {nil, "Workflow version comparison is unavailable."}
    end
  end

  defp present?(value), do: is_binary(value) and value != ""

  defp simulation_scenarios(_scope, nil), do: []

  defp simulation_scenarios(scope, %Workflow{} = workflow) do
    AgenticWorkflows.list_simulation_scenarios(scope, workflow)
  end

  defp selected_simulation_scenario_id([], _scenario_id), do: nil

  defp selected_simulation_scenario_id(scenarios, scenario_id)
       when is_binary(scenario_id) and scenario_id != "" do
    if Enum.any?(scenarios, &(&1.id == scenario_id)) do
      scenario_id
    else
      List.first(scenarios).id
    end
  end

  defp selected_simulation_scenario_id([scenario | _scenarios], _scenario_id), do: scenario.id

  defp run_simulation(
         %{assigns: %{selected_workflow: %Workflow{} = workflow, selected_version: version}} =
           socket,
         scenario_id
       )
       when is_binary(scenario_id) do
    result =
      case AgenticWorkflows.simulate_version(
             socket.assigns.scope,
             workflow,
             version,
             scenario_id
           ) do
        {:ok, projection} -> projection
        {:error, projection} -> projection
      end

    record_simulation(socket, result)

    socket
    |> assign(:simulation_result, result)
    |> assign(:trace_replay_result, nil)
  end

  defp run_simulation(socket, _scenario_id) do
    result = Simulation.safe_error(:not_found)
    record_simulation(socket, result)

    socket
    |> assign(:simulation_result, result)
    |> assign(:trace_replay_result, nil)
  end

  defp replay_simulation_trace(
         %{
           assigns: %{
             selected_workflow: %Workflow{} = workflow,
             selected_version: version,
             simulation_result: %{replay_metadata: metadata}
           }
         } = socket
       ) do
    result =
      case AgenticWorkflows.replay_simulation_trace(
             socket.assigns.scope,
             workflow,
             version,
             metadata
           ) do
        {:ok, projection} -> projection
        {:error, projection} -> projection
      end

    record_trace_replay(socket, result, "latest_simulation")
    assign(socket, :trace_replay_result, result)
  end

  defp replay_simulation_trace(socket) do
    result = Simulation.safe_error(:trace_replay_metadata_unavailable)
    record_trace_replay(socket, result, "latest_simulation")
    assign(socket, :trace_replay_result, result)
  end

  defp load_historical_trace_replay(
         %{assigns: %{selected_workflow: %Workflow{} = workflow, selected_version: version}} =
           socket
       ) do
    result =
      case AgenticWorkflows.latest_trace_replay_metadata(socket.assigns.scope, workflow, version) do
        {:ok, metadata} ->
          case AgenticWorkflows.replay_simulation_trace(
                 socket.assigns.scope,
                 workflow,
                 version,
                 metadata
               ) do
            {:ok, projection} -> projection
            {:error, projection} -> projection
          end

        {:error, projection} ->
          projection
      end

    record_trace_replay(socket, result, "historical_metadata")
    assign(socket, :trace_replay_result, result)
  end

  defp load_historical_trace_replay(socket) do
    result = Simulation.safe_error(:not_found)
    record_trace_replay(socket, result, "historical_metadata")
    assign(socket, :trace_replay_result, result)
  end

  defp run_required_eval(
         %{
           assigns: %{
             selected_workflow: %Workflow{} = workflow,
             selected_version: %{validation_status: "valid"} = version
           }
         } = socket
       ) do
    with {:ok, runtime_scope} <- RuntimeScope.from_tenant(socket.assigns.tenant),
         {:ok, eval_run} <-
           AgenticWorkflows.run_eval_suite(
             runtime_scope,
             workflow,
             version,
             "workflow_eval.planned_tool_answer.required_v1",
             assistant_surface: @surface,
             environment: @environment,
             rollout_scope: @rollout_scope,
             generated_by_id: socket.assigns.current_operator.id
           ),
         {:ok, gate_decision} <-
           AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, @surface,
             environment: @environment,
             rollout_scope: @rollout_scope,
             decided_by_id: socket.assigns.current_operator.id
           ) do
      record_eval_run(socket, eval_run)
      record_gate_decision(socket, gate_decision)

      socket
      |> load_builder(reload_params(socket))
      |> put_flash(:info, eval_gate_flash(gate_decision))
    else
      {:error, reason} ->
        put_flash(socket, :error, eval_gate_error_message(reason))

      _other ->
        put_flash(socket, :error, "Required eval can only run for valid workflow versions.")
    end
  end

  defp run_required_eval(socket) do
    put_flash(socket, :error, "Select a valid workflow version before running evals.")
  end

  defp set_activation_kill_switch(socket) do
    case AgenticWorkflows.set_activation_kill_switch(socket.assigns.scope, @surface, @environment,
           rollout_scope: @rollout_scope,
           reason_code: "operator_requested",
           set_by_id: socket.assigns.current_operator.id,
           metadata: %{"source" => "admin_builder"}
         ) do
      {:ok, kill_switch} ->
        record_kill_switch(socket, kill_switch, "set")

        socket
        |> assign(:pending_kill_switch_action, nil)
        |> load_builder(reload_params(socket))
        |> put_flash(:info, "Activation kill switch set.")

      {:error, _reason} ->
        socket
        |> assign(:pending_kill_switch_action, nil)
        |> put_flash(:error, "Activation kill switch could not be set.")
    end
  end

  defp clear_activation_kill_switch(socket) do
    case AgenticWorkflows.clear_activation_kill_switch(
           socket.assigns.scope,
           @surface,
           @environment,
           rollout_scope: @rollout_scope,
           cleared_by_id: socket.assigns.current_operator.id
         ) do
      {:ok, kill_switch} ->
        record_kill_switch(socket, kill_switch, "clear")

        socket
        |> assign(:pending_kill_switch_action, nil)
        |> load_builder(reload_params(socket))
        |> put_flash(:info, "Activation kill switch cleared.")

      {:error, _reason} ->
        socket
        |> assign(:pending_kill_switch_action, nil)
        |> put_flash(:error, "Activation kill switch could not be cleared.")
    end
  end

  defp builder_path(socket, overrides) do
    query_values =
      %{
        "workflow" => public_id(socket.assigns.selected_workflow),
        "version" => public_id(socket.assigns.selected_version),
        "base_version" => public_id(socket.assigns.diff_base_version),
        "compare_version" => public_id(socket.assigns.diff_compare_version),
        "scenario" => socket.assigns.selected_simulation_scenario_id
      }
      |> Map.merge(overrides)

    query =
      ["workflow", "version", "base_version", "compare_version", "scenario"]
      |> Enum.map(&{&1, Map.get(query_values, &1)})
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> URI.encode_query()

    case query do
      "" -> socket.assigns.owner_path
      query -> "#{socket.assigns.owner_path}?#{query}"
    end
  end

  defp public_id(%{public_id: public_id}), do: public_id
  defp public_id(_record), do: nil

  defp record_simulation(socket, result) do
    workflow = socket.assigns.selected_workflow
    version = socket.assigns.selected_version

    metadata =
      result
      |> Simulation.audit_metadata()
      |> Map.merge(%{
        owner_scope_type: "tenant",
        workflow_ref: workflow && workflow.key,
        workflow_public_id: workflow && workflow.public_id,
        version_public_id: version && version.public_id,
        version_number: version && version.version_number,
        validation_status: version && version.validation_status,
        surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope
      })

    AdminAudit.record_socket(socket, "admin.agentic_workflow.simulate",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_version",
      target_id: (version && version.public_id) || (workflow && workflow.public_id),
      metadata: metadata
    )
  end

  defp record_trace_replay(socket, result, replay_source) do
    workflow = socket.assigns.selected_workflow
    version = socket.assigns.selected_version

    metadata =
      result
      |> Simulation.audit_metadata()
      |> Map.merge(%{
        owner_scope_type: "tenant",
        replay_source: replay_source,
        workflow_ref: workflow && workflow.key,
        workflow_public_id: workflow && workflow.public_id,
        version_public_id: version && version.public_id,
        version_number: version && version.version_number,
        validation_status: version && version.validation_status,
        surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope
      })

    AdminAudit.record_socket(socket, "admin.agentic_workflow.trace_replay",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_version",
      target_id: (version && version.public_id) || (workflow && workflow.public_id),
      metadata: metadata
    )
  end

  defp record_eval_run(socket, eval_run) do
    workflow = socket.assigns.selected_workflow
    version = socket.assigns.selected_version

    AdminAudit.record_socket(socket, "admin.agentic_workflow.eval_run",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_eval_run",
      target_id: eval_run.public_id,
      metadata: %{
        owner_scope_type: "tenant",
        workflow_public_id: workflow.public_id,
        workflow_ref: workflow.key,
        version_public_id: version.public_id,
        suite_ref: eval_run.suite_ref,
        eval_run_public_id: eval_run.public_id,
        status: eval_run.status,
        conclusion: eval_run.conclusion,
        required_case_count: eval_run.required_case_count,
        failed_case_count: eval_run.failed_case_count,
        surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope
      }
    )
  end

  defp record_gate_decision(socket, gate_decision) do
    workflow = socket.assigns.selected_workflow
    version = socket.assigns.selected_version

    AdminAudit.record_socket(socket, "admin.agentic_workflow.eval_gate",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_gate_decision",
      target_id: gate_decision.public_id,
      metadata: %{
        owner_scope_type: "tenant",
        workflow_public_id: workflow.public_id,
        workflow_ref: workflow.key,
        version_public_id: version.public_id,
        gate_decision_public_id: gate_decision.public_id,
        eval_run_public_id: get_in(gate_decision.metadata || %{}, ["eval_run_public_id"]),
        status: gate_decision.status,
        decision: gate_decision.decision,
        reason_codes: gate_decision.reason_codes,
        surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope
      }
    )
  end

  defp record_kill_switch(socket, kill_switch, action) do
    AdminAudit.record_socket(socket, "admin.agentic_workflow.kill_switch",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_activation_kill_switch",
      target_id: kill_switch && kill_switch.public_id,
      metadata: %{
        owner_scope_type: "tenant",
        action: action,
        kill_switch_public_id: kill_switch && kill_switch.public_id,
        status: kill_switch && kill_switch.status,
        reason_code: kill_switch && kill_switch.reason_code,
        surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope
      }
    )
  end

  defp assignment_action_available?(%{assigns: %{selected_version: nil}}, _action), do: false

  defp assignment_action_available?(
         %{
           assigns: %{
             selected_version: %{validation_status: "valid"},
             gate_summary: %{"activation_allowed" => true}
           }
         },
         "activate"
       ),
       do: true

  defp assignment_action_available?(
         %{
           assigns: %{
             selected_version: %{validation_status: "valid"} = version,
             active_assignment: assignment,
             gate_summary: %{"activation_allowed" => true}
           }
         },
         "rollback"
       ) do
    assignment && assignment.workflow_version.id != version.id
  end

  defp assignment_action_available?(_socket, _action), do: false

  defp run_assignment_action(socket, action) do
    with true <- assignment_action_available?(socket, action),
         {:ok, runtime_scope} <- RuntimeScope.from_tenant(socket.assigns.tenant),
         {:ok, assignment} <- persist_assignment_action(socket, runtime_scope, action) do
      record_assignment_action(socket, assignment, action)

      socket
      |> assign(:pending_assignment_action, nil)
      |> load_builder(reload_params(socket))
      |> put_flash(:info, assignment_success_message(action))
    else
      false ->
        socket
        |> assign(:pending_assignment_action, nil)
        |> put_flash(:error, assignment_action_blocked_message(action))

      {:error, reason} ->
        record_assignment_blocked(socket, reason, action)

        socket
        |> assign(:pending_assignment_action, nil)
        |> put_flash(:error, assignment_error_message(reason))
    end
  end

  defp persist_assignment_action(socket, runtime_scope, "activate") do
    AgenticWorkflows.activate_version(runtime_scope, socket.assigns.selected_version, @surface,
      environment: @environment,
      rollout_scope: @rollout_scope,
      activation_reason: "manual",
      activated_by_id: socket.assigns.current_operator.id,
      metadata: %{"source" => "phase_64_admin_builder"}
    )
  end

  defp persist_assignment_action(socket, runtime_scope, "rollback") do
    AgenticWorkflows.rollback_to_version(runtime_scope, socket.assigns.selected_version, @surface,
      environment: @environment,
      rollout_scope: @rollout_scope,
      activated_by_id: socket.assigns.current_operator.id,
      metadata: %{"source" => "phase_64_admin_builder"}
    )
  end

  defp reload_params(socket) do
    %{
      "workflow" => public_id(socket.assigns.selected_workflow),
      "version" => public_id(socket.assigns.selected_version)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp record_assignment_action(socket, assignment, action) do
    version = socket.assigns.selected_version
    workflow = socket.assigns.selected_workflow

    AdminAudit.record_socket(socket, "admin.agentic_workflow.#{action}",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_assignment",
      target_id: assignment.public_id,
      metadata: %{
        owner_scope_type: "tenant",
        workflow_public_id: workflow.public_id,
        workflow_ref: workflow.key,
        version_public_id: version.public_id,
        version_number: version.version_number,
        validation_status: version.validation_status,
        assignment_public_id: assignment.public_id,
        assignment_surface: @surface,
        environment: @environment,
        rollout_scope: @rollout_scope,
        eval_gate: assignment.metadata["eval_gate"]
      }
    )
  end

  defp assignment_success_message("activate"), do: "Workflow version assignment activated."
  defp assignment_success_message("rollback"), do: "Workflow version assignment rolled back."

  defp assignment_action_blocked_message("activate"),
    do: "A valid workflow version with a passing eval gate is required before activation."

  defp assignment_action_blocked_message("rollback"),
    do: "Rollback requires a valid prior version with passing eval gate evidence."

  defp assignment_error_message(:invalid_version_status),
    do: "Only valid workflow versions can be assigned."

  defp assignment_error_message(:workflow_inactive), do: "Inactive workflows cannot be assigned."

  defp assignment_error_message(:assistant_inactive),
    do: "Inactive assistants cannot be assigned."

  defp assignment_error_message(:assistant_not_found), do: "No active assistant is available."
  defp assignment_error_message(:owner_inactive), do: "Inactive owners cannot assign workflows."

  defp assignment_error_message(:unsupported_surface),
    do: "This assignment surface is unsupported."

  defp assignment_error_message(:not_found), do: "Workflow assignment target was not found."

  defp assignment_error_message({:activation_gate_failed, _projection}),
    do: "Activation gate is blocking this assignment."

  defp assignment_error_message(_reason), do: "Workflow assignment could not be updated."

  defp eval_gate_flash(%{decision: "passed"}), do: "Required eval passed."

  defp eval_gate_flash(%{decision: decision}),
    do: "Required eval completed with #{decision} gate."

  defp eval_gate_error_message(:unknown_eval_suite_ref), do: "Required eval suite is unavailable."
  defp eval_gate_error_message(:unsupported_surface), do: "This eval surface is unsupported."
  defp eval_gate_error_message(:not_found), do: "Workflow eval target was not found."
  defp eval_gate_error_message(_reason), do: "Required eval could not be run."

  defp record_assignment_blocked(socket, reason, action) do
    workflow = socket.assigns.selected_workflow
    version = socket.assigns.selected_version

    AdminAudit.record_socket(socket, "admin.agentic_workflow.activation_blocked",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_version",
      target_id: version && version.public_id,
      metadata:
        %{
          owner_scope_type: "tenant",
          action: action,
          workflow_public_id: workflow && workflow.public_id,
          workflow_ref: workflow && workflow.key,
          version_public_id: version && version.public_id,
          surface: @surface,
          environment: @environment,
          rollout_scope: @rollout_scope
        }
        |> Map.merge(assignment_blocked_metadata(reason))
    )
  end

  defp assignment_blocked_metadata({:activation_gate_failed, %{} = projection}) do
    %{
      gate_status: projection["status"],
      gate_decision: projection["decision"],
      reason_codes: projection["reason_codes"],
      gate_policy_ref: projection["gate_policy_ref"],
      gate_mode: projection["gate_mode"],
      eval_run_public_id: projection["eval_run_public_id"]
    }
  end

  defp assignment_blocked_metadata(reason) when is_atom(reason),
    do: %{reason: Atom.to_string(reason)}

  defp assignment_blocked_metadata(_reason), do: %{reason: "assignment_blocked"}

  defp active_assignment(scope) do
    case AgenticWorkflows.active_assignment_summary(scope, @surface, @environment,
           rollout_scope: @rollout_scope
         ) do
      {:ok, assignment} -> {assignment, nil}
      {:error, reason} -> {nil, reason}
    end
  end

  defp gate_summary(_scope, nil, _version), do: AgenticWorkflows.gate_summary(nil, nil, nil)
  defp gate_summary(_scope, _workflow, nil), do: AgenticWorkflows.gate_summary(nil, nil, nil)

  defp gate_summary(scope, workflow, version) do
    AgenticWorkflows.gate_summary(scope, workflow, version,
      assistant_surface: @surface,
      environment: @environment,
      rollout_scope: @rollout_scope
    )
  end

  defp kill_switch_status(scope) do
    AgenticWorkflows.activation_kill_switch_status(scope, @surface, @environment,
      rollout_scope: @rollout_scope
    )
  end

  defp canary_readiness(_scope, _workflow, nil), do: {nil, nil}
  defp canary_readiness(_scope, nil, _version), do: {nil, nil}

  defp canary_readiness(scope, workflow, version) do
    case AgenticWorkflows.canary_observation_summary(scope, workflow, version,
           assistant_surface: @surface,
           environment: @phase68_environment,
           rollout_scope: @phase68_rollout_scope
         ) do
      {:ok, summary} -> {summary, nil}
      {:error, reason} -> {nil, reason}
    end
  end

  defp default_readiness(_scope, _workflow, nil), do: {nil, nil}
  defp default_readiness(_scope, nil, _version), do: {nil, nil}

  defp default_readiness(scope, workflow, version) do
    case AgenticWorkflows.default_readiness_summary(scope, workflow, version,
           environment: @phase69_environment,
           rollout_scope: @phase69_rollout_scope
         ) do
      {:ok, summary} -> {summary, nil}
      {:error, reason} -> {nil, reason}
    end
  end

  defp allow_source_uploads(socket) do
    socket
    |> allow_upload(:mermaid_source,
      accept: ~w(.mmd .mermaid),
      max_entries: 1,
      max_file_size: @mermaid_upload_size
    )
    |> allow_upload(:sidecar_json,
      accept: ~w(.json),
      max_entries: 1,
      max_file_size: @json_upload_size
    )
    |> allow_upload(:compiled_workflow_json,
      accept: ~w(.json),
      max_entries: 1,
      max_file_size: @json_upload_size
    )
  end

  defp source_bundle_attrs(socket, params) do
    SourceBundleForm.decode(params, uploaded_texts(socket))
  end

  defp uploaded_texts(socket) do
    %{
      "mermaid_source" => uploaded_text(socket, :mermaid_source),
      "sidecar_json_text" => uploaded_text(socket, :sidecar_json),
      "compiled_workflow_json_text" => uploaded_text(socket, :compiled_workflow_json)
    }
  end

  defp uploaded_text(socket, upload_name) do
    socket
    |> consume_uploaded_entries(upload_name, fn %{path: path}, _entry ->
      {:ok, File.read!(path)}
    end)
    |> List.first()
  end

  defp preview_workflow(%{key: key, name: name}) do
    %Workflow{key: key, name: name || key}
  end

  defp selected_or_created_workflow(
         %{assigns: %{selected_workflow: %Workflow{} = workflow}},
         _attrs
       ),
       do: {:ok, workflow}

  defp selected_or_created_workflow(socket, attrs) do
    AgenticWorkflows.create_workflow(socket.assigns.scope, attrs)
  end

  defp maybe_clear_source_text(form_attrs, preview) do
    if SourceBundleForm.unsafe_preview?(preview) do
      SourceBundleForm.clear_source_text(form_attrs)
    else
      form_attrs
    end
  end

  defp maybe_put_unsafe_flash(socket, preview) do
    if SourceBundleForm.unsafe_preview?(preview) do
      put_flash(socket, :error, "Unsafe workflow artifact content was rejected and cleared.")
    else
      socket
    end
  end

  defp record_validation(socket, workflow, preview) do
    counts = SourceBundleForm.issue_counts(preview)

    AdminAudit.record_socket(socket, "admin.agentic_workflow.validate",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow",
      target_id: workflow.public_id || workflow.key,
      metadata: %{
        owner_scope_type: "tenant",
        workflow_ref: workflow.key,
        valid: preview.valid?,
        error_count: counts.errors,
        warning_count: counts.warnings,
        info_count: counts.infos
      }
    )
  end

  defp record_version_created(socket, workflow, version, preview) do
    counts = SourceBundleForm.issue_counts(preview)

    AdminAudit.record_socket(socket, "admin.agentic_workflow.version.create",
      tenant_id: socket.assigns.tenant.id,
      target_type: "agentic_workflow_version",
      target_id: version.public_id,
      metadata: %{
        owner_scope_type: "tenant",
        workflow_public_id: workflow.public_id,
        workflow_ref: workflow.key,
        version_public_id: version.public_id,
        version_number: version.version_number,
        validation_status: version.validation_status,
        error_count: counts.errors,
        warning_count: counts.warnings,
        info_count: counts.infos
      }
    )
  end

  defp upload_name("mermaid_source"), do: :mermaid_source
  defp upload_name("sidecar_json"), do: :sidecar_json
  defp upload_name("compiled_workflow_json"), do: :compiled_workflow_json
  defp upload_name(_upload), do: nil

  defp changeset_error(changeset) do
    changeset.errors
    |> Enum.map(fn {field, {message, _opts}} -> "#{field} #{message}" end)
    |> List.first()
    |> case do
      nil -> "Invalid workflow version."
      message -> message
    end
  end
end
