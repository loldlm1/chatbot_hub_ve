defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.Components do
  use AgenticAssistantPlatformVeWeb, :html

  import AgenticAssistantPlatformVeWeb.AdminComponents

  attr :owner_label, :string, required: true
  attr :surface, :string, required: true
  attr :environment, :string, required: true
  attr :rollout_scope, :string, default: "default"
  attr :assignment, :any, default: nil
  attr :assignment_error, :any, default: nil

  def assignment_summary(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-workflow-assignment>
      <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Active assignment
          </p>
          <h2 class="mt-1 font-semibold">{@owner_label}</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Surface {@surface} · environment {@environment} · rollout {@rollout_scope}
          </p>
        </div>
        <.status value={if(@assignment, do: "active", else: "not configured")} compact />
      </div>

      <div :if={@assignment} class="mt-4 grid gap-3 text-sm md:grid-cols-3">
        <.summary_item label="Workflow" value={@assignment.workflow.name} />
        <.summary_item
          label="Version"
          value={"v#{@assignment.workflow_version.version_number} · #{@assignment.workflow_version.validation_status}"}
        />
        <.summary_item label="Assistant" value={@assignment.assistant.public_id} />
      </div>

      <p :if={!@assignment} class="mt-4 text-sm leading-6 text-base-content/70">
        No active workflow assignment exists for this owner and surface. The current live chat
        runtime remains unchanged.
      </p>
    </section>
    """
  end

  attr :workflow_count, :integer, required: true
  attr :version_count, :integer, required: true
  attr :valid_version_count, :integer, required: true
  attr :active_assignment?, :boolean, required: true

  def builder_metrics(assigns) do
    ~H"""
    <section class="grid gap-3 md:grid-cols-4" aria-label="Workflow builder summary">
      <.metric label="Workflows" value={@workflow_count} detail="Owner-scoped definitions" />
      <.metric label="Versions" value={@version_count} detail="Immutable snapshots" />
      <.metric label="Valid" value={@valid_version_count} detail="Activation candidates" />
      <.metric
        label="Assignment"
        value={if(@active_assignment?, do: "Active", else: "None")}
        detail="Assignment only; live runtime migration is deferred"
        status={if(@active_assignment?, do: "active", else: "not configured")}
      />
    </section>
    """
  end

  attr :workflows, :list, required: true
  attr :selected_workflow, :any, default: nil
  attr :owner_path, :string, required: true

  def workflow_list(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100" data-workflow-list>
      <div class="border-b border-base-300 p-4">
        <h2 class="font-semibold">Workflow definitions</h2>
        <p class="mt-1 text-sm leading-6 text-base-content/70">
          Mutable owner-scoped definitions. Runtime and audit always reference immutable versions.
        </p>
      </div>

      <div :if={@workflows == []} class="p-4 text-sm leading-6 text-base-content/70">
        No agentic workflows have been created for this owner.
      </div>

      <ul :if={@workflows != []} class="divide-y divide-base-300">
        <li :for={workflow <- @workflows} class="p-0">
          <.link
            patch={"#{@owner_path}?workflow=#{workflow.public_id}"}
            class={[
              "block min-w-0 p-4 transition hover:bg-base-200/50 focus:outline-none focus:ring-2 focus:ring-primary/40",
              selected_workflow?(@selected_workflow, workflow) && "bg-primary/5"
            ]}
          >
            <div class="flex min-w-0 flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <p class="break-words font-semibold">{workflow.name}</p>
                <p class="mt-1 break-all text-xs text-base-content/60">{workflow.key}</p>
                <p :if={workflow.description} class="mt-2 text-sm leading-6 text-base-content/70">
                  {workflow.description}
                </p>
              </div>
              <.status value={workflow.status} compact />
            </div>
          </.link>
        </li>
      </ul>
    </section>
    """
  end

  attr :versions, :list, required: true
  attr :selected_version, :any, default: nil
  attr :owner_path, :string, required: true
  attr :selected_workflow, :any, default: nil

  def version_list(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100" data-workflow-version-list>
      <div class="border-b border-base-300 p-4">
        <h2 class="font-semibold">Immutable versions</h2>
        <p class="mt-1 text-sm leading-6 text-base-content/70">
          Version rows are append-only snapshots with safe validation metadata.
        </p>
      </div>

      <div :if={!@selected_workflow} class="p-4 text-sm leading-6 text-base-content/70">
        Select a workflow to inspect versions.
      </div>

      <div
        :if={@selected_workflow && @versions == []}
        class="p-4 text-sm leading-6 text-base-content/70"
      >
        This workflow has no versions yet.
      </div>

      <ul :if={@versions != []} class="divide-y divide-base-300">
        <li :for={version <- @versions} class="p-0">
          <.link
            patch={"#{@owner_path}?workflow=#{@selected_workflow.public_id}&version=#{version.public_id}"}
            class={[
              "block min-w-0 p-4 transition hover:bg-base-200/50 focus:outline-none focus:ring-2 focus:ring-primary/40",
              selected_version?(@selected_version, version) && "bg-primary/5"
            ]}
          >
            <div class="flex min-w-0 flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
              <div class="min-w-0">
                <p class="font-semibold">Version {version.version_number}</p>
                <p class="mt-1 break-all text-xs text-base-content/60">{version.public_id}</p>
                <p :if={version.version_label} class="mt-2 text-sm text-base-content/70">
                  {version.version_label}
                </p>
              </div>
              <div class="flex flex-wrap gap-2">
                <.status value={version.validation_status} compact />
                <.status value={version.hash_status} compact />
              </div>
            </div>
          </.link>
        </li>
      </ul>
    </section>
    """
  end

  attr :version, :any, default: nil

  def version_summary(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-workflow-version-summary>
      <div :if={!@version} class="text-sm leading-6 text-base-content/70">
        Select a workflow version to inspect safe metadata.
      </div>

      <div :if={@version}>
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
              Selected version
            </p>
            <h2 class="mt-1 font-semibold">Version {@version.version_number}</h2>
          </div>
          <.status value={@version.validation_status} compact />
        </div>

        <dl class="mt-4 grid gap-3 text-sm md:grid-cols-2">
          <.summary_item label="Public ID" value={@version.public_id} />
          <.summary_item label="Compiler" value={compiler_label(@version)} />
          <.summary_item label="Graph hash" value={@version.graph_hash} />
          <.summary_item label="Compiled hash" value={@version.compiled_hash} />
        </dl>

        <p class="mt-4 text-xs leading-5 text-base-content/60">
          Prompt bodies, raw messages, provider payloads, tool payloads, credentials, tokens,
          authorization headers, and hidden reasoning are not displayed in this builder.
        </p>
      </div>
    </section>
    """
  end

  attr :form, :any, required: true
  attr :uploads, :map, required: true
  attr :selected_workflow, :any, default: nil
  attr :validation_preview, :any, default: nil
  attr :form_error, :string, default: nil

  def source_bundle_form(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100" data-source-bundle-form>
      <div class="border-b border-base-300 p-4">
        <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
          Source bundle
        </p>
        <h2 class="mt-1 font-semibold">Upload or paste Mermaid plus metadata</h2>
        <p class="mt-1 text-sm leading-6 text-base-content/70">
          The editable source is Mermaid plus sidecar JSON. The compiled artifact is required
          until the backend source compiler is implemented.
        </p>
      </div>

      <.form
        for={@form}
        id="workflow-source-bundle-form"
        phx-change="validate_source_bundle_form"
        phx-submit="validate_source_bundle"
        class="space-y-5 p-4"
      >
        <div :if={@form_error} class="rounded-md border border-error/30 bg-error/10 p-3 text-sm">
          {@form_error}
        </div>

        <div class="grid gap-4 md:grid-cols-3">
          <label class="form-control">
            <span class="label font-semibold">Workflow key</span>
            <input
              class="input input-bordered"
              name={@form[:workflow_key].name}
              value={@form[:workflow_key].value}
              placeholder="planned_tool_answer"
              required={!@selected_workflow}
            />
          </label>
          <label class="form-control md:col-span-2">
            <span class="label font-semibold">Workflow name</span>
            <input
              class="input input-bordered"
              name={@form[:workflow_name].name}
              value={@form[:workflow_name].value}
              placeholder="Planned Tool Answer"
              required={!@selected_workflow}
            />
          </label>
        </div>

        <label class="form-control">
          <span class="label font-semibold">Version label</span>
          <input
            class="input input-bordered"
            name={@form[:version_label].name}
            value={@form[:version_label].value}
            placeholder="Initial admin review"
          />
        </label>

        <div class="grid gap-4 xl:grid-cols-3">
          <.source_textarea
            id="source-bundle-mermaid"
            label="Mermaid source"
            field={@form[:mermaid_source]}
            upload={@uploads.mermaid_source}
            rows="14"
          />
          <.source_textarea
            id="source-bundle-sidecar"
            label="Sidecar JSON"
            field={@form[:sidecar_json_text]}
            upload={@uploads.sidecar_json}
            rows="14"
          />
          <.source_textarea
            id="source-bundle-compiled"
            label="Compiled workflow JSON"
            field={@form[:compiled_workflow_json_text]}
            upload={@uploads.compiled_workflow_json}
            rows="14"
          />
        </div>

        <label class="flex items-start gap-3 rounded-md border border-base-300 bg-base-200/30 p-3 text-sm">
          <input
            type="checkbox"
            class="checkbox checkbox-sm mt-0.5"
            name={@form[:persist_invalid].name}
            value="true"
            checked={@form[:persist_invalid].value in [true, "true", "on"]}
          />
          <span>
            <span class="block font-semibold">Persist invalid review snapshots</span>
            <span class="mt-1 block text-base-content/65">
              Unsafe artifacts are still rejected. Invalid snapshots remain blocked from activation.
            </span>
          </span>
        </label>

        <div class="flex flex-wrap gap-2">
          <button type="submit" name="intent" value="validate" class="btn btn-primary">
            Validate source bundle
          </button>
          <button
            type="submit"
            name="intent"
            value="create_version"
            class="btn btn-outline"
            data-create-version-snapshot
          >
            Create version snapshot
          </button>
        </div>
      </.form>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :field, :any, required: true
  attr :upload, :any, required: true
  attr :rows, :string, default: "12"

  def source_textarea(assigns) do
    ~H"""
    <div class="min-w-0">
      <label class="form-control" for={@id}>
        <span class="label font-semibold">{@label}</span>
        <textarea
          id={@id}
          class="textarea textarea-bordered min-h-64 font-mono text-xs leading-5"
          name={@field.name}
          rows={@rows}
          spellcheck="false"
        >{Phoenix.HTML.Form.normalize_value("textarea", @field.value)}</textarea>
      </label>
      <div class="mt-2 rounded-md border border-dashed border-base-300 bg-base-200/20 p-3">
        <.live_file_input
          upload={@upload}
          class="file-input file-input-bordered file-input-sm w-full"
        />
        <div
          :for={entry <- @upload.entries}
          class="mt-2 flex items-center justify-between gap-2 text-xs"
        >
          <span class="min-w-0 truncate">{entry.client_name}</span>
          <button
            type="button"
            phx-click="cancel-upload"
            phx-value-upload={@upload.name}
            phx-value-ref={entry.ref}
            class="btn btn-ghost btn-xs"
          >
            Cancel
          </button>
        </div>
        <p :for={error <- upload_errors(@upload)} class="mt-2 text-xs text-error">
          {upload_error(error)}
        </p>
      </div>
    </div>
    """
  end

  attr :preview, :any, default: nil

  def validation_preview(assigns) do
    assigns = assign(assigns, :report, preview_report(assigns.preview))

    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-validation-preview>
      <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Validation preview
          </p>
          <h2 class="mt-1 font-semibold">
            {if @report, do: "Source bundle report", else: "No validation run yet"}
          </h2>
        </div>
        <.status :if={@report} value={if(@report["valid"], do: "valid", else: "invalid")} compact />
      </div>

      <p :if={!@report} class="mt-3 text-sm leading-6 text-base-content/70">
        Validate a source bundle to see schema, routing, tool grant, and policy issues.
      </p>

      <div :if={@report} class="mt-4 grid gap-3 text-sm md:grid-cols-3">
        <.summary_item label="Errors" value={get_in(@report, ["summary", "error_count"]) || 0} />
        <.summary_item label="Warnings" value={get_in(@report, ["summary", "warning_count"]) || 0} />
        <.summary_item label="Infos" value={get_in(@report, ["summary", "info_count"]) || 0} />
      </div>

      <ul :if={@report} class="mt-4 space-y-2">
        <li
          :for={issue <- Enum.take(validation_issues(@report), 8)}
          class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm"
        >
          <div class="flex flex-wrap items-center gap-2">
            <.status value={issue["severity"] || "info"} compact />
            <span class="break-all font-semibold">{issue["code"]}</span>
            <span class="break-all text-xs text-base-content/60">
              {get_in(issue, ["location", "source"])} {get_in(issue, ["location", "path"])}
            </span>
          </div>
          <p class="mt-2 text-base-content/75">{issue["message"]}</p>
        </li>
      </ul>
    </section>
    """
  end

  attr :versions, :list, required: true
  attr :selected_workflow, :any, default: nil
  attr :selected_version, :any, default: nil
  attr :base_version, :any, default: nil
  attr :compare_version, :any, default: nil
  attr :selected_scenario_id, :string, default: nil
  attr :diff, :map, default: nil
  attr :diff_error, :string, default: nil

  def version_diff_review(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-version-diff>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Version diff
          </p>
          <h2 class="mt-1 font-semibold">Review safe changes before activation</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Compares structured projections only. Raw JSON, prompt bodies, tool payloads, and
            provider payloads are not part of this diff.
          </p>
        </div>
        <.status
          :if={@diff}
          value={if(@diff.summary.same_version?, do: "same version", else: "comparison")}
          compact
        />
      </div>

      <p :if={!@selected_workflow} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow to compare versions.
      </p>

      <p
        :if={@selected_workflow && @versions == []}
        class="mt-4 text-sm leading-6 text-base-content/70"
      >
        This workflow has no versions available for comparison.
      </p>

      <form
        :if={@selected_workflow && @versions != []}
        id="workflow-version-diff-form"
        phx-change="select_diff_versions"
        class="mt-4 grid gap-3 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto]"
      >
        <input type="hidden" name="workflow" value={@selected_workflow.public_id} />
        <input
          :if={@selected_version}
          type="hidden"
          name="version"
          value={@selected_version.public_id}
        />
        <input
          :if={@selected_scenario_id}
          type="hidden"
          name="scenario"
          value={@selected_scenario_id}
        />

        <label class="form-control min-w-0">
          <span class="label font-semibold">Base version</span>
          <select name="base_version" class="select select-bordered w-full">
            <option
              :for={version <- @versions}
              value={version.public_id}
              selected={selected_version?(@base_version, version)}
            >
              {version_option_label(version)}
            </option>
          </select>
        </label>

        <label class="form-control min-w-0">
          <span class="label font-semibold">Comparison version</span>
          <select name="compare_version" class="select select-bordered w-full">
            <option
              :for={version <- @versions}
              value={version.public_id}
              selected={selected_version?(@compare_version, version)}
            >
              {version_option_label(version)}
            </option>
          </select>
        </label>

        <div class="flex items-end">
          <p class="rounded-md border border-base-300 bg-base-200/30 p-3 text-xs leading-5 text-base-content/65">
            Query params preserve this comparison across refresh and browser navigation.
          </p>
        </div>
      </form>

      <div :if={@diff_error} class="mt-4 rounded-md border border-error/30 bg-error/10 p-3 text-sm">
        {@diff_error}
      </div>

      <div :if={@diff} class="mt-5 space-y-4">
        <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-5">
          <.summary_item label="Added" value={@diff.summary.added_count} />
          <.summary_item label="Removed" value={@diff.summary.removed_count} />
          <.summary_item label="Changed" value={@diff.summary.changed_count} />
          <.summary_item label="Unchanged" value={@diff.summary.unchanged_count} />
          <.summary_item label="Activation relevant" value={@diff.summary.activation_relevant_count} />
        </div>

        <div
          :if={@diff.summary.same_version?}
          class="rounded-md border border-base-300 bg-base-200/30 p-3 text-sm leading-6 text-base-content/70"
        >
          The same workflow version is selected on both sides. No review changes are expected.
        </div>

        <div class="space-y-3">
          <details
            :for={group <- @diff.groups}
            class="rounded-md border border-base-300 bg-base-200/20"
            open={diff_group_changed?(group)}
          >
            <summary class="flex cursor-pointer list-none flex-wrap items-center justify-between gap-3 p-4">
              <span class="min-w-0">
                <span class="block break-words font-semibold">{group.label}</span>
                <span class="mt-1 block text-xs text-base-content/60">
                  {diff_group_count(group)} changed · {group.unchanged_count} unchanged
                </span>
              </span>
              <span class="flex flex-wrap gap-2">
                <.status
                  :if={group.activation_relevant?}
                  value="activation relevant"
                  compact
                />
                <.status
                  value={if(diff_group_changed?(group), do: "changed", else: "unchanged")}
                  compact
                />
              </span>
            </summary>

            <div class="grid gap-3 border-t border-base-300 p-4 xl:grid-cols-3">
              <.diff_item_list title="Added" items={group.added} tone="success" />
              <.diff_item_list title="Removed" items={group.removed} tone="warning" />

              <div class="min-w-0">
                <h4 class="text-sm font-semibold">Changed</h4>
                <p
                  :if={group.changed == []}
                  class="mt-2 rounded-md border border-dashed border-base-300 bg-base-100 p-3 text-sm text-base-content/65"
                >
                  No changed entries.
                </p>
                <ul :if={group.changed != []} class="mt-2 space-y-2">
                  <li
                    :for={change <- group.changed}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <p class="break-all font-semibold">{change.label}</p>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      Fields: {compact_join(change.fields)}
                    </p>
                    <dl class="mt-2 space-y-2 text-xs">
                      <div>
                        <dt class="font-semibold text-base-content/60">Before</dt>
                        <dd class="break-words text-base-content/75">{change.before}</dd>
                      </div>
                      <div>
                        <dt class="font-semibold text-base-content/60">After</dt>
                        <dd class="break-words text-base-content/75">{change.after}</dd>
                      </div>
                    </dl>
                  </li>
                </ul>
              </div>
            </div>
          </details>
        </div>
      </div>
    </section>
    """
  end

  attr :selected_workflow, :any, default: nil
  attr :selected_version, :any, default: nil
  attr :scenarios, :list, default: []
  attr :selected_scenario_id, :string, default: nil
  attr :simulation_result, :map, default: nil
  attr :trace_replay_result, :map, default: nil

  def simulation_playground(assigns) do
    assigns =
      assigns
      |> assign(
        :selected_scenario,
        selected_scenario(assigns.scenarios, assigns.selected_scenario_id)
      )
      |> assign(:can_run?, can_run_simulation?(assigns.selected_version, assigns.scenarios))

    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-workflow-simulation>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Simulation playground
          </p>
          <h2 class="mt-1 font-semibold">Run deterministic workflow scenarios</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Uses safe curated inputs and the shadow runtime only. Detailed traces stay ephemeral.
          </p>
        </div>
        <.status
          value={simulation_panel_status(@selected_version, @scenarios)}
          compact
        />
      </div>

      <p :if={!@selected_workflow} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow before running simulation scenarios.
      </p>

      <p
        :if={@selected_workflow && !@selected_version}
        class="mt-4 text-sm leading-6 text-base-content/70"
      >
        Select an immutable workflow version before running a simulation.
      </p>

      <p
        :if={@selected_version && @scenarios == []}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
      >
        No deterministic simulation handler is available for this workflow shape.
      </p>

      <p
        :if={@selected_version && @selected_version.validation_status != "valid"}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
      >
        Simulation requires a valid workflow version. Invalid snapshots remain review-only.
      </p>

      <form
        :if={@selected_version && @scenarios != []}
        id="workflow-simulation-form"
        phx-change="select_simulation_scenario"
        phx-submit="run_simulation"
        class="mt-4 grid gap-3 lg:grid-cols-[minmax(0,1fr)_auto]"
        data-simulation-form
      >
        <label class="form-control min-w-0">
          <span class="label font-semibold">Scenario</span>
          <select name="scenario_id" class="select select-bordered w-full">
            <option
              :for={scenario <- @scenarios}
              value={scenario.id}
              selected={scenario.id == @selected_scenario_id}
            >
              {scenario.label} · {scenario.category}
            </option>
          </select>
          <span :if={@selected_scenario} class="mt-2 text-xs leading-5 text-base-content/65">
            {@selected_scenario.description}
          </span>
        </label>

        <div class="flex items-end">
          <button
            type="submit"
            class="btn btn-primary w-full lg:w-auto"
            disabled={!@can_run?}
            data-run-simulation
          >
            Run simulation
          </button>
        </div>
      </form>

      <div
        :if={@selected_version}
        class="mt-4 flex flex-wrap gap-2"
        data-simulation-trace-replay
      >
        <button
          type="button"
          class="btn btn-outline btn-sm"
          phx-click="replay_simulation_trace"
          disabled={!can_replay_latest?(@simulation_result)}
          data-replay-latest-simulation
        >
          Replay latest simulation
        </button>
        <button
          type="button"
          class="btn btn-ghost btn-sm"
          phx-click="load_historical_trace_replay"
          data-load-historical-replay
        >
          Load historical replay
        </button>
      </div>

      <div :if={@simulation_result} class="mt-5 space-y-4" data-simulation-result>
        <div class="grid gap-3 md:grid-cols-4">
          <.summary_item label="Result" value={@simulation_result.result_status} />
          <.summary_item label="Terminal" value={simulation_terminal(@simulation_result)} />
          <.summary_item label="Scenario" value={get_in(@simulation_result, [:scenario, :id])} />
          <.summary_item
            label="Trace events"
            value={get_in(@simulation_result, [:trace, :event_count]) || 0}
          />
        </div>

        <div
          :if={@simulation_result[:reason_code]}
          class="rounded-md border border-warning/30 bg-warning/10 p-3 text-sm"
        >
          Safe reason: <span class="break-all font-semibold">{@simulation_result.reason_code}</span>
        </div>

        <div class="grid gap-4 xl:grid-cols-2">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Approximate budget</h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Diagnostic estimate only. It is not an activation or rollout gate.
            </p>
            <dl class="mt-3 grid gap-2 sm:grid-cols-2">
              <.summary_item
                label="LLM attempts"
                value={
                  budget_usage(@simulation_result, :llm_attempts_used, :max_llm_attempts_per_turn)
                }
              />
              <.summary_item
                label="Tool rounds"
                value={budget_usage(@simulation_result, :tool_rounds_used, :max_tool_rounds)}
              />
              <.summary_item
                label="Planner attempts"
                value={
                  budget_usage(@simulation_result, :planner_attempts_used, :max_planner_attempts)
                }
              />
              <.summary_item
                label="Pricing"
                value={get_in(@simulation_result, [:budget_estimate, :pricing_lookup])}
              />
            </dl>
          </article>

          <article
            class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4"
            data-simulation-compact-loop
          >
            <h3 class="font-semibold">Loop counters</h3>
            <ul class="mt-3 space-y-2">
              <li
                :for={row <- simulation_items(@simulation_result, :compact_loop)}
                class="rounded-md border border-base-300 bg-base-100 p-3 text-sm"
              >
                <div class="flex items-center justify-between gap-3">
                  <span class="font-semibold">{row.label}</span>
                  <span>{row.used} / {row.max}</span>
                </div>
              </li>
            </ul>
          </article>
        </div>

        <article
          class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4"
          data-simulation-graph-overlay
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
            <div>
              <h3 class="font-semibold">Graph overlay</h3>
              <p class="mt-1 text-xs leading-5 text-base-content/65">
                Selected nodes and edges are marked with text and border emphasis.
              </p>
            </div>
            <.status
              value={"#{length(simulation_items(@simulation_result, :selected_edge_ids))} selected edges"}
              compact
            />
          </div>

          <div class="mt-4 grid gap-4 xl:grid-cols-2">
            <div>
              <h4 class="text-sm font-semibold">Nodes</h4>
              <ul class="mt-2 space-y-2">
                <li
                  :for={node <- get_in(@simulation_result, [:overlay, :nodes]) || []}
                  class={[
                    "min-w-0 rounded-md border bg-base-100 p-3 text-sm",
                    node[:selected?] && "border-primary",
                    !node[:selected?] && "border-base-300"
                  ]}
                >
                  <div class="flex flex-wrap items-center gap-2">
                    <span class="break-all font-semibold">{node[:id]}</span>
                    <.status value={node[:kind] || "node"} compact />
                    <span :if={node[:selected?]} class="text-xs font-semibold">selected</span>
                  </div>
                  <p class="mt-1 break-words text-xs text-base-content/65">
                    {compact_join([
                      node[:label],
                      node[:agent_ref],
                      node[:operation_type],
                      node[:terminal_type]
                    ])}
                  </p>
                </li>
              </ul>
            </div>

            <div>
              <h4 class="text-sm font-semibold">Edges</h4>
              <ul class="mt-2 space-y-2">
                <li
                  :for={edge <- get_in(@simulation_result, [:overlay, :edges]) || []}
                  class={[
                    "min-w-0 rounded-md border bg-base-100 p-3 text-sm",
                    edge[:selected?] && "border-primary",
                    !edge[:selected?] && "border-base-300"
                  ]}
                >
                  <div class="break-all font-semibold">{edge[:from]} -> {edge[:to]}</div>
                  <p class="mt-1 break-all text-xs text-base-content/65">
                    {edge[:condition]}
                  </p>
                  <div class="mt-2 flex flex-wrap gap-2">
                    <.status
                      :if={edge[:evaluated?]}
                      value={"condition #{edge[:condition_result]}"}
                      compact
                    />
                    <span :if={edge[:selected?]} class="text-xs font-semibold">selected</span>
                  </div>
                </li>
              </ul>
            </div>
          </div>
        </article>

        <div class="grid gap-4 xl:grid-cols-2">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Policy and tool decisions</h3>
            <div class="mt-3 grid gap-3 lg:grid-cols-2">
              <div>
                <h4 class="text-sm font-semibold">Context policy</h4>
                <.empty_projection_list
                  :if={simulation_items(@simulation_result, :policy_decisions) == []}
                  message="No policy decisions recorded."
                />
                <ul
                  :if={simulation_items(@simulation_result, :policy_decisions) != []}
                  class="mt-2 space-y-2"
                >
                  <li
                    :for={policy <- simulation_items(@simulation_result, :policy_decisions)}
                    class="rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <p class="break-all font-semibold">
                      {policy["context_policy_ref"] || policy["retrieval_policy_ref"]}
                    </p>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      {compact_join([
                        policy["retrieval_policy_status"],
                        policy["retrieval_scope_mode"],
                        policy["organization_scope_mode"]
                      ])}
                    </p>
                  </li>
                </ul>
              </div>

              <div>
                <h4 class="text-sm font-semibold">Tool authorization</h4>
                <.empty_projection_list
                  :if={simulation_items(@simulation_result, :tool_authorization) == []}
                  message="No tool authorization event recorded."
                />
                <ul
                  :if={simulation_items(@simulation_result, :tool_authorization) != []}
                  class="mt-2 space-y-2"
                >
                  <li
                    :for={tool <- simulation_items(@simulation_result, :tool_authorization)}
                    class="rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="flex flex-wrap items-center gap-2">
                      <span class="break-all font-semibold">{tool["tool_grant_ref"]}</span>
                      <.status value={tool["tool_authorization_status"] || "unknown"} compact />
                    </div>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      {compact_join([
                        tool_names(tool["tool_names"]),
                        tool["blocked_reason"],
                        tool["side_effect_class"]
                      ])}
                    </p>
                  </li>
                </ul>
              </div>
            </div>
          </article>

          <article
            class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4"
            data-simulation-trace
          >
            <h3 class="font-semibold">Trace events</h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Bounded safe metadata only. Raw prompts, messages, provider payloads, and tool payloads are excluded.
            </p>
            <ol class="mt-3 space-y-2">
              <li
                :for={step <- simulation_items(@simulation_result, :expanded_steps)}
                class="rounded-md border border-base-300 bg-base-100 p-3 text-sm"
              >
                <div class="flex flex-wrap items-center gap-2">
                  <span class="font-semibold">#{step["step_index"]}</span>
                  <.status value={step["event"] || "event"} compact />
                  <span :if={step["safe_status"]} class="text-xs">{step["safe_status"]}</span>
                </div>
                <p class="mt-1 break-all text-xs text-base-content/65">
                  {compact_join([
                    step["node_id"],
                    step["edge_id"],
                    step["error_code"],
                    step["terminal_status"]
                  ])}
                </p>
              </li>
            </ol>
          </article>
        </div>
      </div>

      <div :if={@trace_replay_result} class="mt-5 space-y-4" data-simulation-step-audit>
        <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div class="min-w-0">
            <h3 class="font-semibold">Trace replay step audit</h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Safe metadata overlay only. Replay does not reconstruct prompts, messages, provider payloads, or tool payloads.
            </p>
          </div>
          <.status value={@trace_replay_result.result_status || "unavailable"} compact />
        </div>

        <div class="grid gap-3 md:grid-cols-4">
          <.summary_item label="Replay" value={get_in(@trace_replay_result, [:replay, :status])} />
          <.summary_item label="Terminal" value={simulation_terminal(@trace_replay_result)} />
          <.summary_item
            label="Replayed nodes"
            value={length(simulation_items(@trace_replay_result, :selected_node_ids))}
          />
          <.summary_item
            label="Replayed edges"
            value={length(simulation_items(@trace_replay_result, :selected_edge_ids))}
          />
        </div>

        <div
          :if={@trace_replay_result[:reason_code]}
          class="rounded-md border border-warning/30 bg-warning/10 p-3 text-sm"
        >
          Safe reason: <span class="break-all font-semibold">{@trace_replay_result.reason_code}</span>
        </div>

        <article
          :if={simulation_items(@trace_replay_result, :warnings) != []}
          class="min-w-0 rounded-md border border-warning/30 bg-warning/10 p-4"
        >
          <h4 class="text-sm font-semibold">Replay warnings</h4>
          <ul class="mt-2 space-y-2">
            <li
              :for={warning <- simulation_items(@trace_replay_result, :warnings)}
              class="break-all rounded-md border border-warning/30 bg-base-100 p-3 text-sm"
            >
              {warning[:code] || warning["code"]}
            </li>
          </ul>
        </article>

        <div class="grid gap-4 xl:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)]">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h4 class="font-semibold">Replay overlay summary</h4>
            <dl class="mt-3 grid gap-2 text-sm">
              <.summary_item
                label="Trace events"
                value={get_in(@trace_replay_result, [:trace, :event_count]) || 0}
              />
              <.summary_item
                label="Loop counts"
                value={format_safe_map(@trace_replay_result[:loop_counts])}
              />
              <.summary_item
                label="Conditions"
                value={condition_result_summary(@trace_replay_result)}
              />
            </dl>
          </article>

          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h4 class="font-semibold">Step details</h4>
            <.empty_projection_list
              :if={simulation_items(@trace_replay_result, :step_audit) == []}
              message="No replayable steps are available for this metadata."
            />
            <ol
              :if={simulation_items(@trace_replay_result, :step_audit) != []}
              class="mt-3 space-y-2"
            >
              <li
                :for={step <- simulation_items(@trace_replay_result, :step_audit)}
                class="rounded-md border border-base-300 bg-base-100 p-3 text-sm"
              >
                <div class="flex flex-wrap items-center gap-2">
                  <span class="font-semibold">#{step["step_index"]}</span>
                  <.status value={step["event"] || "replayed_step"} compact />
                  <.status :if={step["safe_status"]} value={step["safe_status"]} compact />
                </div>
                <dl class="mt-2 grid gap-2 sm:grid-cols-2">
                  <div
                    :for={{label, value} <- step_detail_rows(step)}
                    class="min-w-0 rounded-md border border-base-300 bg-base-200/30 p-2"
                  >
                    <dt class="text-xs font-semibold uppercase tracking-[0.08em] text-base-content/55">
                      {label}
                    </dt>
                    <dd class="mt-1 break-words text-xs text-base-content/75">
                      {display_value(value)}
                    </dd>
                  </div>
                </dl>
              </li>
            </ol>
          </article>
        </div>
      </div>
    </section>
    """
  end

  attr :selected_version, :any, default: nil
  attr :gate_summary, :map, required: true

  def eval_gate_panel(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-eval-gate-panel>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Eval gate
          </p>
          <h2 class="mt-1 font-semibold">Required deterministic eval</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Activation requires a passing app-managed golden task run for this version and scope.
          </p>
        </div>
        <.status value={gate_status_label(@gate_summary)} compact />
      </div>

      <p :if={!@selected_version} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow version to review eval evidence.
      </p>

      <div :if={@selected_version} class="mt-4 grid gap-3 md:grid-cols-4">
        <.summary_item label="Suite" value={@gate_summary["suite_ref"]} />
        <.summary_item label="Decision" value={@gate_summary["decision"]} />
        <.summary_item
          label="Cases"
          value={"#{@gate_summary["passed_case_count"] || 0}/#{@gate_summary["required_case_count"] || 0} passed"}
        />
        <.summary_item
          label="Baseline"
          value={get_in(@gate_summary, ["baseline", "mode"]) || "unknown"}
        />
      </div>

      <div :if={@selected_version} class="mt-4 grid gap-3 md:grid-cols-2">
        <.summary_item
          label="Latest eval"
          value={@gate_summary["eval_run_public_id"] || "No eval run"}
        />
        <.summary_item
          label="Gate decision"
          value={@gate_summary["gate_decision_public_id"] || "No gate decision"}
        />
      </div>

      <div
        :if={@selected_version && !@gate_summary["activation_allowed"]}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-gate-blocking-reasons
      >
        Blocking reasons:
        <span class="break-words font-semibold">
          {compact_join(@gate_summary["reason_codes"] || [])}
        </span>
      </div>

      <div :if={@selected_version} class="mt-4 flex flex-wrap gap-2">
        <button
          type="button"
          class="btn btn-primary"
          phx-click="run_required_eval"
          disabled={@selected_version.validation_status != "valid"}
          data-run-required-eval
        >
          Run required eval
        </button>
      </div>
    </section>
    """
  end

  attr :kill_switch_status, :map, required: true
  attr :pending_action, :string, default: nil

  def kill_switch_panel(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-kill-switch-panel>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Rollout gate
          </p>
          <h2 class="mt-1 font-semibold">Activation kill switch</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Blocks builder activation gates for this owner, surface, environment, and rollout scope.
          </p>
        </div>
        <.status
          value={
            if(@kill_switch_status["active"], do: "disabled_by_kill_switch", else: "default_scope")
          }
          compact
        />
      </div>

      <div class="mt-4 grid gap-3 md:grid-cols-4">
        <.summary_item label="Mode" value={@kill_switch_status["gate_mode"]} />
        <.summary_item label="Surface" value={@kill_switch_status["assistant_surface"]} />
        <.summary_item label="Environment" value={@kill_switch_status["environment"]} />
        <.summary_item label="Reason" value={@kill_switch_status["reason_code"] || "none"} />
      </div>

      <div class="mt-4 flex flex-wrap gap-2">
        <button
          :if={!@kill_switch_status["active"]}
          type="button"
          class="btn btn-outline"
          phx-click="confirm_kill_switch_action"
          phx-value-action="set"
          data-confirm-set-kill-switch
        >
          Set kill switch
        </button>
        <button
          :if={@kill_switch_status["active"]}
          type="button"
          class="btn btn-outline"
          phx-click="confirm_kill_switch_action"
          phx-value-action="clear"
          data-confirm-clear-kill-switch
        >
          Clear kill switch
        </button>
      </div>

      <div
        :if={@pending_action in ["set", "clear"]}
        class="mt-4 rounded-md border border-primary/30 bg-primary/10 p-4"
        data-kill-switch-confirmation
      >
        <h3 class="font-semibold">
          Confirm {if(@pending_action == "set", do: "kill switch", else: "clear kill switch")}
        </h3>
        <p class="mt-2 text-sm leading-6 text-base-content/75">
          This changes builder activation gates only. Live chat traffic routing remains unchanged.
        </p>
        <div class="mt-4 flex flex-wrap gap-2">
          <button
            :if={@pending_action == "set"}
            type="button"
            class="btn btn-primary"
            phx-click="set_activation_kill_switch"
            data-set-kill-switch
          >
            Confirm kill switch
          </button>
          <button
            :if={@pending_action == "clear"}
            type="button"
            class="btn btn-primary"
            phx-click="clear_activation_kill_switch"
            data-clear-kill-switch
          >
            Confirm clear
          </button>
          <button
            type="button"
            class="btn btn-ghost"
            phx-click="cancel_kill_switch_action"
            data-cancel-kill-switch-action
          >
            Cancel
          </button>
        </div>
      </div>
    </section>
    """
  end

  attr :selected_version, :any, default: nil
  attr :readiness, :map, default: nil
  attr :error, :any, default: nil

  def canary_readiness_panel(assigns) do
    assigns =
      assigns
      |> assign(:status_label, canary_status_label(assigns.readiness, assigns.error))
      |> assign(:observation, safe_map(assigns.readiness && assigns.readiness["observation"]))
      |> assign(:counts, safe_map(assigns.readiness && assigns.readiness["counts"]))
      |> assign(:gate, safe_map(assigns.readiness && assigns.readiness["deterministic_gate"]))
      |> assign(
        :live_eval,
        safe_map(assigns.readiness && assigns.readiness["live_provider_eval"])
      )
      |> assign(:rollback, safe_map(assigns.readiness && assigns.readiness["rollback_review"]))
      |> assign(:assignment, safe_map(assigns.readiness && assigns.readiness["assignment"]))
      |> assign(
        :rollback_trigger_codes,
        safe_list(
          assigns.readiness && get_in(assigns.readiness, ["rollback_review", "trigger_codes"])
        )
      )

    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-canary-readiness>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Canary readiness
          </p>
          <h2 class="mt-1 font-semibold">Assignment-backed staging canary</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Tenant storefront canary evidence while broad traffic remains on static default.
          </p>
        </div>
        <.status value={@status_label} compact />
      </div>

      <p :if={!@selected_version} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow version to review canary readiness.
      </p>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-4">
        <.summary_item label="Runtime default" value={@readiness["runtime_default"]} />
        <.summary_item
          label="Canary scope"
          value={"#{@readiness["environment"]} · #{@readiness["rollout_scope"]}"}
        />
        <.summary_item label="Assignment" value={@assignment["status"] || "missing"} />
        <.summary_item label="Rollback recommendation" value={@rollback["recommendation"]} />
      </div>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-4">
        <.summary_item label="Deterministic gate" value={@gate["status"] || "missing"} />
        <.summary_item label="Live eval" value={@live_eval["status"] || "missing"} />
        <.summary_item
          label="Observation"
          value={"#{@counts["canary_turn_count"] || 0}/#{@observation["min_canary_turns"] || 0} turns"}
        />
        <.summary_item label="Observation status" value={@observation["status"] || "missing"} />
      </div>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-3">
        <.summary_item label="Workflow version" value={@readiness["workflow_version_public_id"]} />
        <.summary_item
          label="Assignment public ID"
          value={@readiness["assignment_public_id"] || "none"}
        />
        <.summary_item
          label="Live eval public ID"
          value={@live_eval["eval_run_public_id"] || "none"}
        />
      </div>

      <div
        :if={@selected_version && @readiness && @rollback_trigger_codes != []}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-canary-trigger-codes
      >
        Trigger codes:
        <span class="break-words font-semibold">
          {compact_join(@rollback_trigger_codes)}
        </span>
      </div>

      <p
        :if={@selected_version && !@readiness && @error}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-canary-readiness-error
      >
        Canary readiness unavailable: <span class="font-semibold">{display_value(@error)}</span>
      </p>
    </section>
    """
  end

  attr :selected_version, :any, default: nil
  attr :active_assignment, :any, default: nil
  attr :gate_summary, :map, required: true
  attr :surface, :string, required: true
  attr :environment, :string, required: true
  attr :rollout_scope, :string, required: true
  attr :pending_action, :string, default: nil

  def assignment_action_panel(assigns) do
    assigns =
      assigns
      |> assign(:can_activate?, can_activate?(assigns.selected_version, assigns.gate_summary))
      |> assign(
        :can_rollback?,
        can_rollback?(assigns.selected_version, assigns.active_assignment, assigns.gate_summary)
      )

    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-assignment-actions>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Assignment controls
          </p>
          <h2 class="mt-1 font-semibold">Activate or roll back assignments</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            These actions update workflow assignments only. Live chat runtime migration remains
            deferred.
          </p>
        </div>
        <.status
          value={if(@active_assignment, do: "active assignment", else: "no assignment")}
          compact
        />
      </div>

      <div :if={!@selected_version} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow version before changing assignments.
      </div>

      <div :if={@selected_version} class="mt-4 grid gap-3 md:grid-cols-4">
        <.summary_item label="Target version" value={"v#{@selected_version.version_number}"} />
        <.summary_item label="Target status" value={@selected_version.validation_status} />
        <.summary_item label="Surface" value={@surface} />
        <.summary_item label="Environment" value={"#{@environment} · #{@rollout_scope}"} />
      </div>

      <p
        :if={@selected_version && @selected_version.validation_status != "valid"}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
      >
        Only valid workflow versions can be activated or used as rollback targets.
      </p>

      <div :if={@selected_version} class="mt-4 flex flex-wrap gap-2">
        <button
          type="button"
          class="btn btn-primary"
          phx-click="confirm_assignment_action"
          phx-value-action="activate"
          disabled={!@can_activate?}
          data-confirm-activation
        >
          Review activation
        </button>
        <button
          type="button"
          class="btn btn-outline"
          phx-click="confirm_assignment_action"
          phx-value-action="rollback"
          disabled={!@can_rollback?}
          data-confirm-rollback
        >
          Review rollback
        </button>
      </div>

      <p
        :if={
          @selected_version && @selected_version.validation_status == "valid" &&
            !@gate_summary["activation_allowed"]
        }
        class="mt-3 text-xs leading-5 text-base-content/60"
      >
        Run the required eval and pass the activation gate before activating this version.
      </p>

      <p
        :if={
          @selected_version && @selected_version.validation_status == "valid" &&
            @gate_summary["activation_allowed"] && !@can_rollback?
        }
        class="mt-3 text-xs leading-5 text-base-content/60"
      >
        Rollback is available when another active assignment exists for this owner and surface.
      </p>

      <div
        :if={@pending_action in ["activate", "rollback"] && @selected_version}
        class="mt-4 rounded-md border border-primary/30 bg-primary/10 p-4"
        data-assignment-confirmation
      >
        <h3 class="font-semibold">
          Confirm {if(@pending_action == "activate", do: "activation", else: "rollback")}
        </h3>
        <p class="mt-2 text-sm leading-6 text-base-content/75">
          Current active version: <span class="font-semibold">{active_assignment_label(@active_assignment)}</span>.
          Target version: <span class="font-semibold">v{@selected_version.version_number}</span>.
          Assignment surface: <span class="font-semibold">{@surface}</span>.
        </p>
        <div class="mt-4 flex flex-wrap gap-2">
          <button
            :if={@pending_action == "activate"}
            type="button"
            class="btn btn-primary"
            phx-click="activate_version"
            data-activate-version
          >
            Confirm activation
          </button>
          <button
            :if={@pending_action == "rollback"}
            type="button"
            class="btn btn-primary"
            phx-click="rollback_version"
            data-rollback-version
          >
            Confirm rollback
          </button>
          <button
            type="button"
            class="btn btn-ghost"
            phx-click="cancel_assignment_action"
            data-cancel-assignment-action
          >
            Cancel
          </button>
        </div>
      </div>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :items, :list, required: true
  attr :tone, :string, default: "neutral"

  def diff_item_list(assigns) do
    ~H"""
    <div class="min-w-0">
      <h4 class="text-sm font-semibold">{@title}</h4>
      <p
        :if={@items == []}
        class="mt-2 rounded-md border border-dashed border-base-300 bg-base-100 p-3 text-sm text-base-content/65"
      >
        No {String.downcase(@title)} entries.
      </p>
      <ul :if={@items != []} class="mt-2 space-y-2">
        <li
          :for={item <- @items}
          class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
        >
          <div class="flex flex-wrap items-center gap-2">
            <span class="break-all font-semibold">{item.label}</span>
            <.status value={@tone} compact />
          </div>
          <p class="mt-1 break-words text-xs text-base-content/65">{item.value}</p>
        </li>
      </ul>
    </div>
    """
  end

  attr :projection, :map, default: nil

  def workflow_projection_preview(assigns) do
    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-workflow-projection>
      <div :if={!@projection} class="text-sm leading-6 text-base-content/70">
        Select a workflow version to inspect graph topology, safe source, contracts, and policy metadata.
      </div>

      <div :if={@projection} class="space-y-5">
        <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div class="min-w-0">
            <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
              Structured preview
            </p>
            <h2 class="mt-1 break-words font-semibold">
              {@projection.workflow_key || "Workflow"} · version {@projection.version_number}
            </h2>
            <p class="mt-1 text-sm leading-6 text-base-content/70">
              Safe projection from persisted workflow artifacts. Prompt bodies and operational payloads
              are intentionally excluded.
            </p>
          </div>
          <div class="flex flex-wrap gap-2">
            <.status value={@projection.validation_status} compact />
            <.status value={@projection.hash_status} compact />
          </div>
        </div>

        <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
          <.summary_item label="Nodes" value={@projection.summary.node_count} />
          <.summary_item label="Edges" value={@projection.summary.edge_count} />
          <.summary_item label="Agents" value={@projection.summary.agent_count} />
          <.summary_item label="Tool grants" value={@projection.summary.tool_grant_count} />
        </div>

        <div class="grid gap-4 2xl:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)]">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
              <div>
                <h3 class="font-semibold">Mermaid source</h3>
                <p class="mt-1 text-xs leading-5 text-base-content/65">
                  Rendered as escaped text from the persisted, artifact-safe version.
                </p>
              </div>
              <span class="rounded-full border border-base-300 px-2 py-1 text-xs font-semibold">
                Text only
              </span>
            </div>
            <pre class="mt-3 max-h-96 overflow-auto rounded-md border border-base-300 bg-base-100 p-3 text-xs leading-5"><code class="whitespace-pre-wrap break-words">{@projection.mermaid_source || "Unavailable"}</code></pre>
          </article>

          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Graph topology</h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Node and edge metadata only; predicates are summarized from safe compiled artifacts.
            </p>

            <div class="mt-4 grid gap-4 xl:grid-cols-2">
              <div>
                <h4 class="text-sm font-semibold">Nodes</h4>
                <.empty_projection_list :if={@projection.nodes == []} message="No nodes found." />
                <ul :if={@projection.nodes != []} class="mt-2 space-y-2">
                  <li
                    :for={node <- @projection.nodes}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="flex min-w-0 flex-wrap items-center gap-2">
                      <span class="break-all font-semibold">{node.id}</span>
                      <.status value={node.kind || "node"} compact />
                    </div>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      {compact_join([node.label, node.agent_type, node.operation_type, node.stage])}
                    </p>
                  </li>
                </ul>
              </div>

              <div>
                <h4 class="text-sm font-semibold">Edges</h4>
                <.empty_projection_list :if={@projection.edges == []} message="No edges found." />
                <ul :if={@projection.edges != []} class="mt-2 space-y-2">
                  <li
                    :for={edge <- @projection.edges}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="break-all font-semibold">{edge.from} -> {edge.to}</div>
                    <p class="mt-1 break-all text-xs text-base-content/65">
                      {edge.condition}
                    </p>
                    <.status :if={edge.fallback?} value="fallback" compact />
                  </li>
                </ul>
              </div>
            </div>
          </article>
        </div>

        <div class="grid gap-4 xl:grid-cols-2">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Agents and operations</h3>
            <div class="mt-4 grid gap-4 2xl:grid-cols-2">
              <div>
                <h4 class="text-sm font-semibold">Agents</h4>
                <.empty_projection_list :if={@projection.agents == []} message="No agents found." />
                <ul :if={@projection.agents != []} class="mt-2 space-y-2">
                  <li
                    :for={agent <- @projection.agents}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="flex flex-wrap items-center gap-2">
                      <span class="break-all font-semibold">{agent.name || agent.id}</span>
                      <.status value={agent.type || "agent"} compact />
                    </div>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      Schema {display_value(agent.schema_ref)} · prompts {agent.prompt_count}
                    </p>
                    <p :if={agent.tool_grant_ref} class="mt-1 break-all text-xs text-base-content/65">
                      Grant {agent.tool_grant_ref}
                    </p>
                  </li>
                </ul>
              </div>

              <div>
                <h4 class="text-sm font-semibold">Operations</h4>
                <.empty_projection_list
                  :if={@projection.operations == []}
                  message="No operations found."
                />
                <ul :if={@projection.operations != []} class="mt-2 space-y-2">
                  <li
                    :for={operation <- @projection.operations}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="break-all font-semibold">{operation.id}</div>
                    <p class="mt-1 break-words text-xs text-base-content/65">
                      {compact_join([operation.type, operation.policy_ref, operation.tool_grant_ref])}
                    </p>
                  </li>
                </ul>
              </div>
            </div>
          </article>

          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Schemas and prompt refs</h3>
            <div class="mt-4 grid gap-4 2xl:grid-cols-2">
              <div>
                <h4 class="text-sm font-semibold">Schemas</h4>
                <.empty_projection_list :if={@projection.schemas == []} message="No schemas found." />
                <ul :if={@projection.schemas != []} class="mt-2 space-y-2">
                  <li
                    :for={schema <- @projection.schemas}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="break-all font-semibold">{schema.name}</div>
                    <p class="mt-1 break-all text-xs text-base-content/65">
                      {compact_join([schema.version, schema.source, schema.dialect])}
                    </p>
                    <p class="mt-1 break-all text-xs text-base-content/55">
                      {schema.hash}
                    </p>
                  </li>
                </ul>
              </div>

              <div>
                <h4 class="text-sm font-semibold">Prompt refs</h4>
                <.empty_projection_list
                  :if={@projection.prompts == []}
                  message="No prompt refs found."
                />
                <ul :if={@projection.prompts != []} class="mt-2 space-y-2">
                  <li
                    :for={prompt <- @projection.prompts}
                    class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
                  >
                    <div class="break-all font-semibold">{prompt.name}</div>
                    <p class="mt-1 break-all text-xs text-base-content/65">
                      Agent {prompt.agent} · {compact_join([prompt.version, prompt.source])}
                    </p>
                    <p class="mt-1 break-all text-xs text-base-content/55">{prompt.hash}</p>
                  </li>
                </ul>
              </div>
            </div>
          </article>
        </div>

        <div class="grid gap-4 xl:grid-cols-2">
          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Tool grants</h3>
            <.empty_projection_list :if={@projection.tool_grants == []} message="No grants found." />
            <ul :if={@projection.tool_grants != []} class="mt-3 space-y-2">
              <li
                :for={grant <- @projection.tool_grants}
                class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
              >
                <div class="flex flex-wrap items-center gap-2">
                  <span class="break-all font-semibold">{grant.id}</span>
                  <.status value={grant.side_effect_class || "tool grant"} compact />
                  <.status
                    value={if(grant.approval_required, do: "approval required", else: "no approval")}
                    compact
                  />
                </div>
                <p class="mt-1 break-words text-xs text-base-content/65">
                  {compact_join([grant.argument_policy, grant.result_projection])}
                </p>
                <p class="mt-1 break-words text-xs text-base-content/65">
                  Tools: {tool_names(grant.tools)}
                </p>
              </li>
            </ul>
          </article>

          <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
            <h3 class="font-semibold">Policy summary</h3>
            <dl class="mt-3 grid gap-2 text-sm sm:grid-cols-2">
              <div
                :for={{label, value} <- policy_rows(@projection.policies)}
                class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3"
              >
                <dt class="text-xs font-semibold uppercase tracking-[0.08em] text-base-content/55">
                  {label}
                </dt>
                <dd class="mt-1 break-words">{display_value(value)}</dd>
              </div>
            </dl>
          </article>
        </div>

        <article class="min-w-0 rounded-md border border-base-300 bg-base-200/20 p-4">
          <h3 class="font-semibold">Validation issues</h3>
          <p class="mt-1 text-xs leading-5 text-base-content/65">
            Issue locations are safe source/path references when the validator provides them.
          </p>
          <.empty_projection_list
            :if={@projection.validation_issues == []}
            message="No validation issues recorded for this version."
          />
          <ul :if={@projection.validation_issues != []} class="mt-3 space-y-2">
            <li
              :for={issue <- @projection.validation_issues}
              class="min-w-0 rounded-md border border-base-300 bg-base-100 p-3 text-sm"
            >
              <div class="flex flex-wrap items-center gap-2">
                <.status value={issue.severity || "info"} compact />
                <span class="break-all font-semibold">{issue.code}</span>
                <span class="break-all text-xs text-base-content/60">
                  {compact_join([issue.source, issue.path])}
                </span>
              </div>
              <p class="mt-2 break-words text-base-content/75">{issue.message}</p>
            </li>
          </ul>
        </article>
      </div>
    </section>
    """
  end

  attr :message, :string, required: true

  def empty_projection_list(assigns) do
    ~H"""
    <p class="mt-2 rounded-md border border-dashed border-base-300 bg-base-100 p-3 text-sm text-base-content/65">
      {@message}
    </p>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  def summary_item(assigns) do
    ~H"""
    <div class="min-w-0 rounded-md border border-base-300 bg-base-200/30 p-3">
      <dt class="text-xs font-semibold uppercase tracking-[0.08em] text-base-content/55">
        {@label}
      </dt>
      <dd class="mt-1 break-words text-sm text-base-content">{display_value(@value)}</dd>
    </div>
    """
  end

  defp selected_workflow?(nil, _workflow), do: false
  defp selected_workflow?(selected, workflow), do: selected.id == workflow.id

  defp selected_version?(nil, _version), do: false
  defp selected_version?(selected, version), do: selected.id == version.id

  defp selected_scenario([], _scenario_id), do: nil

  defp selected_scenario(scenarios, scenario_id) do
    Enum.find(scenarios, &(&1.id == scenario_id)) || List.first(scenarios)
  end

  defp can_run_simulation?(%{validation_status: "valid"}, scenarios), do: scenarios != []
  defp can_run_simulation?(_version, _scenarios), do: false

  defp can_replay_latest?(%{replay_metadata: metadata}) when is_map(metadata), do: true
  defp can_replay_latest?(_result), do: false

  defp simulation_panel_status(nil, _scenarios), do: "no version"
  defp simulation_panel_status(_version, []), do: "unsupported"
  defp simulation_panel_status(%{validation_status: "valid"}, _scenarios), do: "ready"
  defp simulation_panel_status(_version, _scenarios), do: "review only"

  defp simulation_terminal(result) do
    status = get_in(result, [:terminal, :status])
    node_id = get_in(result, [:terminal, :node_id])
    compact_join([status, node_id])
  end

  defp budget_usage(result, used_key, max_key) do
    used = get_in(result, [:budget_estimate, :selected_path, used_key]) || 0
    max = get_in(result, [:budget_estimate, :hard_limits, max_key]) || "unknown"
    "#{used} / #{max}"
  end

  defp simulation_items(result, key) when is_map(result) do
    case Map.get(result, key) do
      values when is_list(values) -> values
      _value -> []
    end
  end

  defp simulation_items(_result, _key), do: []

  defp condition_result_summary(result) do
    result
    |> simulation_items(:condition_results)
    |> Enum.take(8)
    |> Enum.map(fn
      %{"edge_id" => edge_id, "result" => value} ->
        "#{edge_id}=#{format_safe_scalar(value)}"

      %{edge_id: edge_id, result: value} ->
        "#{edge_id}=#{format_safe_scalar(value)}"

      _entry ->
        nil
    end)
    |> compact_join()
  end

  defp step_detail_rows(step) do
    [
      {"Node", step["node_id"]},
      {"Node kind", step["node_kind"]},
      {"Agent", compact_join([step["agent_ref"], step["agent_type"]])},
      {"Schema", step["schema_ref"]},
      {"Edge", step["edge_id"]},
      {"Condition", step["condition_result"]},
      {"Terminal", compact_join([step["terminal_status"], step["terminal_node_id"]])},
      {"Loop counts", format_safe_map(step["loop_counts"])},
      {"Policy", compact_join([step["context_policy_ref"], step["retrieval_policy_ref"]])},
      {"Tool grant", step["tool_grant_ref"]},
      {"Tool status", step["tool_authorization_status"]},
      {"Blocked reason", step["blocked_reason"]},
      {"Error", step["error_code"]}
    ]
    |> Enum.reject(fn
      {_label, nil} -> true
      {_label, ""} -> true
      {_label, "Unavailable"} -> true
      _row -> false
    end)
  end

  defp gate_status_label(%{"activation_allowed" => true}), do: "passed"
  defp gate_status_label(%{"decision" => decision}) when is_binary(decision), do: decision
  defp gate_status_label(_summary), do: "missing_eval"

  defp canary_status_label(%{"rollback_review" => %{"recommendation" => "ready"}}, _error),
    do: "assignment_ready"

  defp canary_status_label(
         %{"rollback_review" => %{"recommendation" => "rollback_recommended"}},
         _error
       ),
       do: "assignment_blocked"

  defp canary_status_label(%{"observation" => %{"status" => status}}, _error)
       when is_binary(status),
       do: status

  defp canary_status_label(_readiness, nil), do: "static_default"
  defp canary_status_label(_readiness, _error), do: "assignment_blocked"

  defp safe_map(value) when is_map(value), do: value
  defp safe_map(_value), do: %{}

  defp safe_list(value) when is_list(value), do: value
  defp safe_list(_value), do: []

  defp can_activate?(%{validation_status: "valid"}, %{"activation_allowed" => true}), do: true
  defp can_activate?(_version, _gate_summary), do: false

  defp can_rollback?(
         %{validation_status: "valid", id: version_id},
         %{workflow_version: active},
         %{"activation_allowed" => true}
       )
       when not is_nil(active),
       do: active.id != version_id

  defp can_rollback?(_version, _active_assignment, _gate_summary), do: false

  defp active_assignment_label(%{workflow_version: version}) when not is_nil(version) do
    "v#{version.version_number}"
  end

  defp active_assignment_label(_assignment), do: "none"

  defp version_option_label(version) do
    label =
      [version.version_label, version.validation_status]
      |> Enum.reject(&is_nil/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(" · ")

    case label do
      "" -> "Version #{version.version_number}"
      label -> "Version #{version.version_number} · #{label}"
    end
  end

  defp diff_group_changed?(group), do: diff_group_count(group) > 0

  defp diff_group_count(group) do
    length(group.added) + length(group.removed) + length(group.changed)
  end

  defp compiler_label(version) do
    [version.compiler_name, version.compiler_version]
    |> Enum.reject(&is_nil/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" ")
    |> case do
      "" -> "Unavailable"
      value -> value
    end
  end

  defp display_value(nil), do: "Unavailable"
  defp display_value(""), do: "Unavailable"
  defp display_value(true), do: "Yes"
  defp display_value(false), do: "No"
  defp display_value(value) when is_map(value), do: format_safe_map(value)
  defp display_value(value) when is_list(value), do: compact_join(value)
  defp display_value(value), do: value

  defp format_safe_map(value) when is_map(value) and map_size(value) > 0 do
    value
    |> Enum.take(8)
    |> Enum.map(fn {key, value} -> "#{key}=#{format_safe_scalar(value)}" end)
    |> compact_join()
  end

  defp format_safe_map(_value), do: "Unavailable"

  defp format_safe_scalar(nil), do: "Unavailable"
  defp format_safe_scalar(true), do: "true"
  defp format_safe_scalar(false), do: "false"
  defp format_safe_scalar(value) when is_binary(value), do: value
  defp format_safe_scalar(value) when is_number(value), do: to_string(value)
  defp format_safe_scalar(value) when is_atom(value), do: Atom.to_string(value)
  defp format_safe_scalar(_value), do: "Unavailable"

  defp compact_join(values) do
    values
    |> List.wrap()
    |> Enum.map(&format_safe_scalar/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.reject(&(&1 == "Unavailable"))
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" · ")
    |> case do
      "" -> "Unavailable"
      value -> value
    end
  end

  defp tool_names(items) when is_list(items) do
    items
    |> Enum.map(fn
      %{name: name} -> name
      %{"name" => name} -> name
      name when is_binary(name) -> name
      _item -> nil
    end)
    |> compact_join()
  end

  defp tool_names(_items), do: "Unavailable"

  defp policy_rows(policy) when is_map(policy) do
    [
      {"Context", policy.context_id},
      {"Retrieval", compact_join([policy.retrieval_mode, policy.retrieval_scope])},
      {"Retrieval top k", policy.top_k},
      {"Memory", compact_join([policy.memory_mode, policy.memory_write_mode])},
      {"Memory layers", policy.memory_read_layers},
      {"Prompt visibility", policy.prompt_content_visibility},
      {"Manifest projection", policy.manifest_projection_id},
      {"Workflow state projection", policy.workflow_state_projection_id},
      {"Organization scope", policy.organization_scope_mode},
      {"Artifact tenant IDs", policy.allow_artifact_tenant_ids},
      {"LLM attempts", policy.max_llm_attempts},
      {"Tool rounds", policy.max_tool_rounds},
      {"Planner attempts", policy.max_planner_attempts},
      {"Retry budget", policy.retry_strict_schema_budget},
      {"Approval required", policy.approval_required_count},
      {"Phase 62 blocked", policy.approval_blocked_count}
    ]
  end

  defp policy_rows(_policy), do: []

  defp preview_report(%{report: report}), do: report
  defp preview_report(_preview), do: nil

  defp validation_issues(%{"errors" => errors, "warnings" => warnings, "infos" => infos}) do
    List.wrap(errors) ++ List.wrap(warnings) ++ List.wrap(infos)
  end

  defp validation_issues(_report), do: []

  defp upload_error(:too_large), do: "File is too large."
  defp upload_error(:too_many_files), do: "Only one file can be selected."
  defp upload_error(:not_accepted), do: "File type is not accepted."
  defp upload_error(error), do: inspect(error)
end
