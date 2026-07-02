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
  defp display_value(value), do: value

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
