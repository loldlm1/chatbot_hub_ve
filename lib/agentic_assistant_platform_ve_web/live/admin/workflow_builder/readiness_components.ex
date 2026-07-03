defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.ReadinessComponents do
  use AgenticAssistantPlatformVeWeb, :html

  import AgenticAssistantPlatformVeWeb.AdminComponents

  attr :selected_version, :any, default: nil
  attr :readiness, :map, default: nil
  attr :error, :any, default: nil

  def default_readiness_panel(assigns) do
    assigns =
      assigns
      |> assign(:status_label, default_status_label(assigns.readiness, assigns.error))
      |> assign(:observation, safe_map(assigns.readiness && assigns.readiness["observation"]))
      |> assign(:counts, safe_map(assigns.readiness && assigns.readiness["counts"]))
      |> assign(:gate, safe_map(assigns.readiness && assigns.readiness["deterministic_gate"]))
      |> assign(
        :live_eval,
        safe_map(assigns.readiness && assigns.readiness["live_provider_eval"])
      )
      |> assign(:seal, safe_map(assigns.readiness && assigns.readiness["readiness_seal"]))
      |> assign(:assignment, safe_map(assigns.readiness && assigns.readiness["assignment"]))
      |> assign(:rollback, safe_map(assigns.readiness && assigns.readiness["rollback_review"]))
      |> assign(
        :rollback_trigger_codes,
        safe_list(
          assigns.readiness && get_in(assigns.readiness, ["rollback_review", "trigger_codes"])
        )
      )

    ~H"""
    <section class="rounded-lg border border-base-300 bg-base-100 p-4" data-default-readiness>
      <div class="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between">
        <div class="min-w-0">
          <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
            Default readiness
          </p>
          <h2 class="mt-1 font-semibold">Assignment-backed staging default</h2>
          <p class="mt-1 text-sm leading-6 text-base-content/70">
            Tenant storefront default evidence for `assignment_default`.
          </p>
        </div>
        <.status value={@status_label} compact />
      </div>

      <p :if={!@selected_version} class="mt-4 text-sm leading-6 text-base-content/70">
        Select a workflow version to review default readiness.
      </p>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-4">
        <.readiness_item
          label="Default scope"
          value={"#{@readiness["environment"]} · #{@readiness["rollout_scope"]}"}
        />
        <.readiness_item label="Assignment" value={@assignment["status"] || "missing"} />
        <.readiness_item label="Preflight" value={@readiness["preflight_status"] || "missing"} />
        <.readiness_item label="Readiness seal" value={@seal["status"] || "missing"} />
      </div>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-4">
        <.readiness_item label="Deterministic gate" value={@gate["status"] || "missing"} />
        <.readiness_item label="Live eval" value={@live_eval["status"] || "missing"} />
        <.readiness_item
          label="Observation"
          value={"#{@counts["default_turn_count"] || 0}/#{@observation["min_default_turns"] || 0} turns"}
        />
        <.readiness_item
          label="Rollback recommendation"
          value={@rollback["recommendation"] || "unknown"}
        />
      </div>

      <div :if={@selected_version && @readiness} class="mt-4 grid gap-3 md:grid-cols-3">
        <.readiness_item label="Workflow version" value={@readiness["workflow_version_public_id"]} />
        <.readiness_item
          label="Assignment public ID"
          value={@readiness["assignment_public_id"] || "none"}
        />
        <.readiness_item
          label="Live eval public ID"
          value={@live_eval["eval_run_public_id"] || "none"}
        />
      </div>

      <div
        :if={@selected_version && @readiness && @readiness["blocked_reason"]}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-default-blocked-reason
      >
        Blocked reason: <span class="break-words font-semibold">{@readiness["blocked_reason"]}</span>
      </div>

      <div
        :if={@selected_version && @readiness && @rollback_trigger_codes != []}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-default-trigger-codes
      >
        Trigger codes:
        <span class="break-words font-semibold">{Enum.join(@rollback_trigger_codes, ", ")}</span>
      </div>

      <p
        :if={@selected_version && !@readiness && @error}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3 text-sm leading-6"
        data-default-readiness-error
      >
        Default readiness unavailable: <span class="font-semibold">{inspect(@error)}</span>
      </p>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, default: nil

  def readiness_item(assigns) do
    ~H"""
    <div class="min-w-0 rounded-md border border-base-300 bg-base-200/30 p-3">
      <dt class="text-xs font-semibold uppercase tracking-[0.08em] text-base-content/55">
        {@label}
      </dt>
      <dd class="mt-1 break-words text-sm text-base-content/80">
        {display_value(@value)}
      </dd>
    </div>
    """
  end

  defp default_status_label(%{"readiness_status" => status}, _error) when is_binary(status),
    do: status

  defp default_status_label(_readiness, nil), do: "default_pending"
  defp default_status_label(_readiness, _error), do: "default_blocked"

  defp safe_map(value) when is_map(value), do: value
  defp safe_map(_value), do: %{}

  defp safe_list(value) when is_list(value), do: Enum.filter(value, &is_binary/1)
  defp safe_list(_value), do: []

  defp display_value(nil), do: "none"
  defp display_value(""), do: "none"
  defp display_value(value) when is_binary(value), do: value
  defp display_value(value) when is_integer(value), do: Integer.to_string(value)
  defp display_value(value) when is_boolean(value), do: to_string(value)
  defp display_value(value), do: inspect(value)
end
