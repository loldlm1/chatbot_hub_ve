defmodule AgenticAssistantPlatformVeWeb.AdminComponents do
  use AgenticAssistantPlatformVeWeb, :html

  alias AgenticAssistantPlatformVe.AdminOperations.PromptEvidence
  alias AgenticAssistantPlatformVe.AdminOperations.PromptPreview
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :eyebrow, :string, default: nil
  attr :back, :string, default: nil
  slot :metadata
  slot :actions

  def page_header(assigns) do
    ~H"""
    <header class="flex min-w-0 flex-col gap-4 border-b border-base-300 pb-5 sm:flex-row sm:items-end sm:justify-between">
      <div class="min-w-0">
        <.link
          :if={@back}
          navigate={@back}
          class="mb-2 inline-flex min-h-10 items-center gap-1.5 text-sm font-semibold text-base-content/70 hover:text-base-content"
        >
          <.icon name="hero-arrow-left" class="size-4" /> Back
        </.link>
        <p :if={@eyebrow} class="text-xs font-bold uppercase tracking-[0.12em] text-primary">
          {@eyebrow}
        </p>
        <h1 class="admin-technical-value mt-1 text-2xl font-semibold tracking-tight sm:text-3xl">
          {@title}
        </h1>
        <p :if={@subtitle} class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
          {@subtitle}
        </p>
        <div :if={@metadata != []} class="mt-3 flex flex-wrap items-center gap-2 text-xs">
          {render_slot(@metadata)}
        </div>
      </div>
      <div :if={@actions != []} class="flex shrink-0 flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </header>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :detail, :string, default: nil
  attr :href, :string, default: nil
  attr :status, :string, default: nil

  def metric(assigns) do
    ~H"""
    <article class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4 shadow-sm">
      <div class="flex min-w-0 items-start justify-between gap-3">
        <p class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">{@label}</p>
        <.status :if={@status} value={@status} compact />
      </div>
      <p class="admin-technical-value mt-2 text-2xl font-semibold tracking-tight">{@value}</p>
      <p :if={@detail} class="mt-1 text-xs leading-5 text-base-content/65">{@detail}</p>
      <.link
        :if={@href}
        navigate={@href}
        class="mt-3 inline-flex min-h-10 items-center gap-1 text-sm font-semibold text-primary"
      >
        Open <.icon name="hero-arrow-right" class="size-4" />
      </.link>
    </article>
    """
  end

  attr :context, :map, required: true
  attr :spend, :map, required: true

  def admin_budget_meters(assigns) do
    assigns =
      assigns
      |> assign(:context, assigns.context || %{})
      |> assign(:spend, assigns.spend || %{})

    ~H"""
    <section
      class="rounded-lg border border-base-300 bg-base-100 p-4"
      aria-labelledby="admin-budget-meters-title"
      data-admin-budget-meters
    >
      <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.1em] text-base-content/60">
            Budget meters
          </p>
          <h2 id="admin-budget-meters-title" class="mt-1 font-semibold">
            Context window and provider spend
          </h2>
          <p class="mt-1 max-w-3xl text-sm leading-6 text-base-content/70">
            Context pressure estimates compaction risk. Provider spend tracks cumulative LLM work,
            including failed-attempt tokens and cost.
          </p>
        </div>
        <.evidence_level level="diagnostics" />
      </div>

      <div class="mt-4 grid gap-4 lg:grid-cols-2">
        <article
          class="rounded-md border border-base-300 bg-base-200/25 p-3"
          data-context-pressure
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
            <div>
              <h3 class="font-semibold">Context window</h3>
              <p class="mt-1 text-xs leading-5 text-base-content/65">
                Estimated retained prompt context against the compaction threshold.
              </p>
            </div>
            <.status
              value={budget_context_state(@context.state)}
              tone={budget_context_tone(@context.state)}
              compact
            />
          </div>

          <div class="mt-4">
            <p class="admin-technical-value text-2xl font-semibold tracking-tight">
              {budget_tokens(@context.retained_context_tokens)}
            </p>
            <p class="mt-1 text-xs text-base-content/60">
              Compaction threshold: {budget_tokens(@context.compaction_threshold_tokens)}
            </p>
          </div>

          <.meter_bar
            id="context-window-pressure-meter"
            label="Context window pressure"
            percent={@context.pressure_percent}
            tone={budget_context_tone(@context.state)}
          />

          <p
            :if={@context.unavailable_reason}
            class="mt-2 text-xs leading-5 text-base-content/60"
          >
            {@context.unavailable_reason}
          </p>

          <dl class="mt-4 grid gap-2 text-xs sm:grid-cols-2">
            <.budget_kv label="Budget mode" value={@context.budget_mode || "unknown"} />
            <.budget_kv label="Hard cap" value={budget_tokens(@context.hard_cap_tokens)} />
            <.budget_kv label="Hard-cap used" value={budget_percent(@context.hard_cap_percent)} />
            <.budget_kv label="Source" value={@context.source_label || "Unavailable"} />
          </dl>
        </article>

        <article
          class="rounded-md border border-base-300 bg-base-200/25 p-3"
          data-provider-spend
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
            <div>
              <h3 class="font-semibold">Provider spend</h3>
              <p class="mt-1 text-xs leading-5 text-base-content/65">
                Total provider work for this scope, separated from context-window pressure.
              </p>
            </div>
            <.status
              value={budget_cost_basis(@spend.cost_basis)}
              tone={budget_spend_tone(@spend.failed_token_share_percent)}
              compact
            />
          </div>

          <div class="mt-4">
            <p class="admin-technical-value text-2xl font-semibold tracking-tight">
              {budget_tokens(@spend.total_provider_tokens)}
            </p>
            <p class="mt-1 text-xs text-base-content/60">
              Failed-attempt tokens: {budget_tokens(@spend.failed_provider_tokens)}
            </p>
          </div>

          <.meter_bar
            id="provider-failed-token-share-meter"
            label="Failed provider-token share"
            percent={@spend.failed_token_share_percent}
            tone={budget_spend_tone(@spend.failed_token_share_percent)}
          />

          <dl class="mt-4 grid gap-2 text-xs sm:grid-cols-2">
            <.budget_kv
              label="Attempts"
              value={"#{budget_number(@spend.attempt_count)} total / #{budget_number(@spend.failed_attempt_count)} failed"}
            />
            <.budget_kv
              label="Failed share"
              value={budget_percent(@spend.failed_token_share_percent)}
            />
            <.budget_kv
              label="Estimated cost"
              value={format_money_micros(@spend.estimated_cost_micros || 0)}
            />
            <.budget_kv
              label="Provider actual"
              value={format_money_micros(@spend.provider_actual_cost_micros || 0)}
            />
          </dl>

          <div :if={@spend.phase_spend not in [nil, []]} class="mt-4">
            <p class="text-xs font-semibold uppercase tracking-[0.08em] text-base-content/55">
              Phase spend
            </p>
            <ul class="mt-2 flex flex-wrap gap-1.5">
              <li
                :for={phase <- Enum.take(@spend.phase_spend || [], 4)}
                class="rounded-full border border-base-300 bg-base-100 px-2 py-1 text-xs"
              >
                {phase.phase}: {budget_tokens(phase.provider_tokens)}
              </li>
            </ul>
          </div>

          <p :if={@spend.most_expensive_turn} class="mt-3 text-xs text-base-content/60">
            Most expensive turn:
            <span class="font-semibold">{@spend.most_expensive_turn.turn_id}</span>
            · {budget_tokens(@spend.most_expensive_turn.provider_tokens)}
          </p>
        </article>
      </div>
    </section>
    """
  end

  attr :value, :any, required: true
  attr :label, :string, default: nil
  attr :tone, :atom, default: nil
  attr :compact, :boolean, default: false

  def status(assigns) do
    assigns =
      assigns
      |> assign(:display_label, assigns.label || humanize_status(assigns.value))
      |> assign(:status_tone, assigns.tone || status_tone(assigns.value))

    ~H"""
    <span
      class={[
        "inline-flex max-w-full items-center gap-1.5 rounded-full border font-semibold",
        @compact && "px-2 py-0.5 text-[0.6875rem]",
        !@compact && "min-h-7 px-2.5 py-1 text-xs",
        status_tone_class(@status_tone)
      ]}
      data-status={to_string(@value || "unknown")}
    >
      <span
        class={["size-1.5 shrink-0 rounded-full", status_dot_class(@status_tone)]}
        aria-hidden="true"
      />
      <span class="truncate">{@display_label}</span>
    </span>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, default: "Filters"
  attr :summary, :string, default: nil
  slot :inner_block, required: true
  slot :actions

  def filter_bar(assigns) do
    ~H"""
    <section
      class="min-w-0 max-w-full rounded-lg border border-base-300 bg-base-100 p-4"
      aria-labelledby={"#{@id}-title"}
    >
      <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h2 id={"#{@id}-title"} class="text-sm font-semibold">{@title}</h2>
          <p :if={@summary} class="mt-0.5 text-xs text-base-content/60">{@summary}</p>
        </div>
        <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
          {render_slot(@actions)}
        </div>
      </div>
      <div class="mt-4 grid min-w-0 max-w-full gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  attr :page, :integer, required: true
  attr :page_size, :integer, required: true
  attr :previous, :string, default: nil
  attr :next, :string, default: nil
  attr :label, :string, default: "Results"

  def pagination(assigns) do
    ~H"""
    <nav
      class="flex flex-col gap-3 border-t border-base-300 pt-4 sm:flex-row sm:items-center sm:justify-between"
      aria-label={"#{@label} pagination"}
    >
      <p class="text-xs text-base-content/60">
        Page <span class="font-semibold text-base-content">{@page}</span>
        · up to <span class="font-semibold text-base-content">{@page_size}</span>
        records
      </p>
      <div class="flex items-center gap-2">
        <.link
          :if={@previous}
          navigate={@previous}
          class="btn btn-outline btn-sm"
          aria-label={"Previous #{@label} page"}
        >
          <.icon name="hero-chevron-left" class="size-4" /> Previous
        </.link>
        <span :if={!@previous} class="btn btn-outline btn-sm btn-disabled" aria-disabled="true">
          <.icon name="hero-chevron-left" class="size-4" /> Previous
        </span>
        <.link
          :if={@next}
          navigate={@next}
          class="btn btn-outline btn-sm"
          aria-label={"Next #{@label} page"}
        >
          Next <.icon name="hero-chevron-right" class="size-4" />
        </.link>
        <span :if={!@next} class="btn btn-outline btn-sm btn-disabled" aria-disabled="true">
          Next <.icon name="hero-chevron-right" class="size-4" />
        </span>
      </div>
    </nav>
    """
  end

  attr :rows, :list, required: true
  attr :empty_title, :string, default: "No records"
  attr :empty_message, :string, default: "No records match the current view."

  def record_list(assigns) do
    ~H"""
    <ul
      :if={@rows != []}
      class="divide-y divide-base-300 rounded-lg border border-base-300 bg-base-100"
    >
      <li :for={row <- @rows} class="min-w-0 p-4">
        <article class="flex min-w-0 flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
          <div class="min-w-0">
            <p class="admin-technical-value font-semibold">{presentation_value(row, :title, "-")}</p>
            <p
              :if={presentation_value(row, :subtitle)}
              class="admin-technical-value mt-1 text-xs text-base-content/60"
            >
              {presentation_value(row, :subtitle)}
            </p>
            <dl
              :if={presentation_value(row, :metadata, []) != []}
              class="mt-3 flex min-w-0 flex-wrap gap-x-5 gap-y-2 text-xs"
            >
              <div :for={{label, value} <- presentation_value(row, :metadata, [])} class="min-w-0">
                <dt class="text-base-content/55">{label}</dt>
                <dd class="admin-technical-value mt-0.5 font-medium">{value}</dd>
              </div>
            </dl>
          </div>
          <div class="flex shrink-0 items-center gap-2">
            <.status
              :if={presentation_value(row, :status)}
              value={presentation_value(row, :status)}
              compact
            />
            <.link
              :if={presentation_value(row, :href)}
              navigate={presentation_value(row, :href)}
              class="btn btn-ghost btn-sm"
            >
              Open <span class="sr-only">{presentation_value(row, :title, "record")}</span>
            </.link>
          </div>
        </article>
      </li>
    </ul>
    <.state_panel :if={@rows == []} kind={:empty} title={@empty_title} message={@empty_message} />
    """
  end

  attr :items, :list, required: true
  attr :empty_message, :string, default: "No timeline events are available."

  def timeline(assigns) do
    ~H"""
    <ol :if={@items != []} class="relative ml-2 border-l border-base-300">
      <li :for={item <- @items} class="relative min-w-0 pb-6 pl-6 last:pb-0">
        <span
          class="absolute -left-[0.42rem] top-1.5 size-3 rounded-full border-2 border-base-100 bg-primary"
          aria-hidden="true"
        />
        <div class="flex min-w-0 flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div class="min-w-0">
            <h3 class="admin-technical-value text-sm font-semibold">
              {presentation_value(item, :title, "Event")}
            </h3>
            <p
              :if={presentation_value(item, :description)}
              class="mt-1 text-sm leading-6 text-base-content/70"
            >
              {presentation_value(item, :description)}
            </p>
          </div>
          <div class="flex shrink-0 flex-wrap items-center gap-2">
            <.status
              :if={presentation_value(item, :status)}
              value={presentation_value(item, :status)}
              compact
            />
            <time
              :if={presentation_value(item, :timestamp)}
              class="text-xs text-base-content/55"
            >
              {presentation_value(item, :timestamp)}
            </time>
          </div>
        </div>
      </li>
    </ol>
    <p :if={@items == []} class="text-sm text-base-content/60">{@empty_message}</p>
    """
  end

  attr :level, :string, required: true

  def evidence_level(assigns) do
    assigns = assign(assigns, :evidence, evidence_presentation(assigns.level))

    ~H"""
    <span
      class="inline-flex items-center gap-1.5 rounded-md border border-base-300 bg-base-100 px-2 py-1 text-xs font-semibold"
      title={@evidence.description}
    >
      <.icon name={@evidence.icon} class="size-4" />
      {@evidence.label}
    </span>
    """
  end

  attr :diagnosis, :any, default: nil
  attr :category, :string, default: nil
  attr :label, :string, default: nil
  attr :severity, :any, default: "unknown"
  attr :recovery_state, :any, default: nil
  attr :message, :string, default: nil
  attr :summary, :string, default: nil
  attr :next_action, :any, default: nil
  attr :evidence, :list, default: []
  attr :version, :string, default: nil
  attr :rule_id, :any, default: nil
  attr :compact, :boolean, default: false

  def diagnosis(assigns) do
    diagnosis = assigns.diagnosis || %{}
    next_action = presentation_value(diagnosis, :next_action, assigns.next_action) || %{}

    assigns =
      assigns
      |> assign(
        :diagnosis_category,
        presentation_value(diagnosis, :category, assigns.category) || "unknown"
      )
      |> assign(
        :diagnosis_label,
        presentation_value(diagnosis, :label, assigns.label) || "Unknown failure"
      )
      |> assign(
        :diagnosis_severity,
        presentation_value(diagnosis, :severity, assigns.severity) || "unknown"
      )
      |> assign(
        :diagnosis_recovery_state,
        presentation_value(diagnosis, :recovery_state, assigns.recovery_state)
      )
      |> assign(
        :diagnosis_summary,
        presentation_value(diagnosis, :summary, assigns.summary || assigns.message)
      )
      |> assign(
        :diagnosis_evidence,
        presentation_value(diagnosis, :evidence, assigns.evidence) || []
      )
      |> assign(
        :diagnosis_version,
        presentation_value(diagnosis, :version, assigns.version)
      )
      |> assign(:diagnosis_rule_id, presentation_value(diagnosis, :rule_id, assigns.rule_id))
      |> assign(:next_action_title, presentation_value(next_action, :title))
      |> assign(:next_action_message, presentation_value(next_action, :message))

    ~H"""
    <section
      class={[
        "min-w-0 rounded-lg border border-base-300 bg-base-100",
        @compact && "p-3",
        !@compact && "p-4"
      ]}
      aria-label="Diagnosis"
      data-diagnosis-category={@diagnosis_category}
      data-diagnosis-recovery={to_string(@diagnosis_recovery_state || "unknown")}
      data-diagnosis-version={@diagnosis_version}
      data-diagnosis-compact={to_string(@compact)}
    >
      <div class="flex flex-wrap items-center gap-2">
        <.status value={@diagnosis_severity} compact={@compact} />
        <span
          :if={@diagnosis_recovery_state}
          class="text-xs font-semibold text-base-content/65"
        >
          Recovery: {humanize_status(@diagnosis_recovery_state)}
        </span>
      </div>
      <h3 class={["font-semibold", @compact && "mt-2 text-sm", !@compact && "mt-3"]}>
        {@diagnosis_label}
      </h3>
      <p class="admin-technical-value mt-1 text-xs text-base-content/55">
        {@diagnosis_category}<span :if={@diagnosis_version}> · {@diagnosis_version}</span>
        <span :if={@diagnosis_rule_id}>
          · {to_string(@diagnosis_rule_id)}
        </span>
      </p>
      <p
        :if={@diagnosis_summary}
        class={[
          "text-base-content/70",
          @compact && "mt-2 text-xs leading-5",
          !@compact && "mt-3 text-sm leading-6"
        ]}
      >
        {@diagnosis_summary}
      </p>
      <div :if={@diagnosis_evidence != []} class={[@compact && "mt-2", !@compact && "mt-3"]}>
        <p class="text-[0.6875rem] font-bold uppercase tracking-[0.08em] text-base-content/55">
          Evidence fields
        </p>
        <ul class="mt-1.5 flex min-w-0 flex-wrap gap-1.5" aria-label="Diagnosis evidence fields">
          <li
            :for={field <- @diagnosis_evidence}
            class="admin-technical-value max-w-full rounded-md bg-base-200 px-2 py-1 text-[0.6875rem] text-base-content/70"
          >
            {field}
          </li>
        </ul>
      </div>
      <aside
        :if={@next_action_title || @next_action_message}
        class={[
          "rounded-md border border-info/25 bg-info/5",
          @compact && "mt-2 p-2.5",
          !@compact && "mt-3 p-3"
        ]}
        aria-label="Advisory next action"
      >
        <p class="text-[0.6875rem] font-bold uppercase tracking-[0.08em] text-info">
          Advisory only
        </p>
        <p :if={@next_action_title} class="mt-1 text-sm font-semibold">{@next_action_title}</p>
        <p
          :if={@next_action_message}
          class={[
            "text-base-content/70",
            @compact && "mt-1 text-xs leading-5",
            !@compact && "mt-1 text-sm leading-6"
          ]}
        >
          {@next_action_message}
        </p>
      </aside>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :message, :string, required: true
  attr :tone, :atom, values: [:neutral, :info, :warning], default: :info
  attr :href, :string, default: nil
  attr :action_label, :string, default: "Review"

  def recommendation(assigns) do
    ~H"""
    <aside class={["rounded-lg border p-4", recommendation_class(@tone)]} aria-label="Recommendation">
      <div class="flex items-start gap-3">
        <.icon name="hero-light-bulb" class="mt-0.5 size-5 shrink-0" />
        <div class="min-w-0">
          <h3 class="font-semibold">{@title}</h3>
          <p class="mt-1 text-sm leading-6">{@message}</p>
          <.link
            :if={@href}
            navigate={@href}
            class="mt-3 inline-flex min-h-10 items-center text-sm font-semibold underline"
          >
            {@action_label}
          </.link>
        </div>
      </div>
    </aside>
    """
  end

  attr :kind, :atom, values: [:loading, :empty, :warning, :failure, :degraded], required: true
  attr :title, :string, required: true
  attr :message, :string, required: true
  slot :actions

  def state_panel(assigns) do
    assigns = assign(assigns, :state, state_presentation(assigns.kind))

    ~H"""
    <section
      class={["rounded-lg border p-6 text-center", @state.class]}
      role={if @kind in [:warning, :failure, :degraded], do: "status"}
      aria-live={if @kind == :loading, do: "polite"}
    >
      <.icon
        name={@state.icon}
        class={["mx-auto size-6", @kind == :loading && "motion-safe:animate-spin"]}
      />
      <h3 class="mt-3 font-semibold">{@title}</h3>
      <p class="mx-auto mt-1 max-w-xl text-sm leading-6 text-base-content/70">{@message}</p>
      <div :if={@actions != []} class="mt-4 flex flex-wrap justify-center gap-2">
        {render_slot(@actions)}
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :content, :any, required: true
  attr :format, :atom, values: [:text, :json], default: :text
  attr :copyable, :boolean, default: true

  def safe_code_viewer(assigns) do
    assigns = assign(assigns, :safe_content, safe_code_content(assigns.content, assigns.format))

    ~H"""
    <section class="min-w-0" aria-labelledby={"#{@id}-label"}>
      <div class="mb-2 flex items-center justify-between gap-3">
        <h3
          id={"#{@id}-label"}
          class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60"
        >
          {@label}
        </h3>
        <button
          :if={@copyable}
          type="button"
          class="btn btn-ghost btn-xs"
          aria-label={"Copy #{@label}"}
          title={"Copy #{@label}"}
          data-copy-control
          phx-click={JS.dispatch("aapv:copy", detail: %{target: @id})}
        >
          <.icon name="hero-clipboard" class="size-4" /> Copy
        </button>
        <span
          :if={@copyable}
          id={"#{@id}-copy-status"}
          class="sr-only"
          aria-live="polite"
          aria-atomic="true"
          data-copy-status-for={@id}
        />
      </div>
      <pre id={@id} class="admin-code-viewer">{@safe_content}</pre>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :string, default: nil
  slot :actions

  def admin_header(assigns) do
    page_header(assigns)
  end

  attr :workspace, :map, required: true

  def tenant_workspace_nav(assigns) do
    assigns =
      assign(
        assigns,
        :public_id_target,
        "tenant-workspace-public-id-#{assigns.workspace.tenant_id}"
      )

    ~H"""
    <section
      class="tenant-workspace"
      aria-labelledby="tenant-workspace-title"
      data-tenant-workspace={@workspace.tenant_id}
    >
      <div class="tenant-workspace__identity">
        <div class="min-w-0">
          <p class="tenant-workspace__eyebrow">Tenant workspace</p>
          <p id="tenant-workspace-title" class="tenant-workspace__name">
            {@workspace.name}
          </p>
          <div class="tenant-workspace__public-id">
            <span id={@public_id_target} class="admin-technical-value">
              {@workspace.public_id}
            </span>
            <button
              type="button"
              class="tenant-workspace__copy"
              aria-label="Copy tenant public ID"
              title="Copy tenant public ID"
              phx-click={JS.dispatch("aapv:copy", detail: %{target: @public_id_target})}
            >
              <.icon name="hero-clipboard" class="size-4" />
            </button>
          </div>
        </div>

        <div class="tenant-workspace__signals" aria-label="Tenant health">
          <.status value={@workspace.status} label={"Status: #{@workspace.status}"} compact />
          <.status value={@workspace.tier} label={"Tier: #{@workspace.tier}"} tone={:neutral} compact />
          <.status
            value={@workspace.health.value}
            label={@workspace.health.label}
            tone={@workspace.health.tone}
            compact
          />
        </div>
      </div>

      <nav class="tenant-workspace__nav" aria-label="Tenant workspace sections">
        <.link
          :for={item <- @workspace.sections}
          navigate={item.href}
          class={[
            "tenant-workspace__link",
            item.key == @workspace.section && "tenant-workspace__link--current"
          ]}
          aria-current={item.key == @workspace.section && "page"}
        >
          <.icon name={item.icon} class="size-4 shrink-0" />
          <span>{item.label}</span>
        </.link>
      </nav>

      <div class="tenant-workspace__mobile">
        <label for={"tenant-workspace-section-#{@workspace.tenant_id}"}>Workspace section</label>
        <select
          id={"tenant-workspace-section-#{@workspace.tenant_id}"}
          class="select select-bordered w-full"
          data-admin-tenant-section-select
          data-tenant-root={~p"/admin/tenants/#{@workspace.tenant_id}"}
        >
          <option
            :for={item <- @workspace.sections}
            value={item.href}
            selected={item.key == @workspace.section}
          >
            {item.label}
          </option>
        </select>
      </div>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :href, :string, default: nil

  def stat(assigns) do
    assigns
    |> assign(:detail, nil)
    |> assign(:status, nil)
    |> metric()
  end

  attr :value, :any, required: true

  def badge(assigns) do
    assigns
    |> assign(:label, nil)
    |> assign(:tone, nil)
    |> assign(:compact, true)
    |> status()
  end

  attr :rows, :list, required: true

  def count_table(assigns) do
    ~H"""
    <table class="table table-sm">
      <tbody>
        <tr :for={{label, count} <- Enum.sort(@rows)}>
          <td>{label}</td>
          <td class="text-right font-semibold">{count}</td>
        </tr>
        <tr :if={@rows == [] || @rows == %{}}>
          <td class="text-base-content/60">No data</td>
          <td></td>
        </tr>
      </tbody>
    </table>
    """
  end

  attr :snapshots, :list, required: true
  attr :tenant_id, :any, default: nil
  attr :empty_label, :string, default: "No workflow-state snapshots recorded."

  def workflow_state_timeline(assigns) do
    ~H"""
    <div class="space-y-3">
      <article
        :for={snapshot <- @snapshots}
        class="rounded-md border border-base-300 bg-base-200/20 p-3"
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div class="min-w-0">
            <p class="text-sm font-semibold">
              {workflow_snapshot_phase(snapshot)}
              <span class="text-base-content/50">
                #{workflow_snapshot_metric(snapshot.phase_index)}
              </span>
            </p>
            <p class="mt-1 break-all font-mono text-xs text-base-content/60">
              {workflow_snapshot_metric(snapshot.state_hash_short)}
            </p>
          </div>
          <div class="flex flex-wrap items-center gap-2 text-xs">
            <.badge value={snapshot.evidence_status || "unknown"} />
            <.link
              :if={@tenant_id && snapshot.llm_attempt_id}
              navigate={~p"/admin/tenants/#{@tenant_id}/attempts/#{snapshot.llm_attempt_id}"}
              class="link link-primary"
            >
              attempt {snapshot.llm_attempt_id}
            </.link>
            <span :if={!snapshot.llm_attempt_id} class="text-base-content/60">no attempt</span>
          </div>
        </div>

        <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
          <div>
            <dt class="text-base-content/60">Action</dt>
            <dd class="break-words">{workflow_snapshot_metric(snapshot.action)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Round</dt>
            <dd>{workflow_snapshot_metric(snapshot.round_index || snapshot.tool_rounds_used)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Candidates</dt>
            <dd>{workflow_snapshot_counts(snapshot)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Terminal</dt>
            <dd>{workflow_snapshot_metric(snapshot.terminal_reason)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Contract</dt>
            <dd>{workflow_snapshot_metric(snapshot.workflow_contract)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Limit reached</dt>
            <dd>{workflow_snapshot_metric(snapshot.tool_round_limit_reached)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Step</dt>
            <dd>{workflow_snapshot_metric(snapshot.chat_turn_workflow_step_id)}</dd>
          </div>
          <div>
            <dt class="text-base-content/60">Recorded</dt>
            <dd>{format_datetime(snapshot.inserted_at)}</dd>
          </div>
        </dl>

        <div :if={workflow_snapshot_limitations(snapshot) != []} class="mt-3">
          <p class="text-xs font-semibold uppercase text-base-content/60">Limitations</p>
          <ul class="mt-2 flex flex-wrap gap-2">
            <li
              :for={limitation <- workflow_snapshot_limitations(snapshot)}
              class="rounded-full border border-base-300 bg-base-100 px-2 py-1 text-xs"
            >
              {limitation}
            </li>
          </ul>
        </div>

        <details :if={snapshot.details != %{}} class="mt-3">
          <summary class="cursor-pointer text-xs font-semibold uppercase text-base-content/60">
            Compact snapshot
          </summary>
          <pre class="mt-2 max-h-80 overflow-auto whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs">{safe_json(snapshot.details)}</pre>
        </details>
      </article>
      <p :if={@snapshots == []} class="text-sm text-base-content/60">{@empty_label}</p>
    </div>
    """
  end

  attr :manifest, :map, required: true
  attr :id_prefix, :string, default: "prompt-manifest"
  attr :open, :boolean, default: true
  attr :prompt_previews, :map, default: %{}
  attr :reveal_enabled, :boolean, default: false
  attr :reveal_event, :string, default: "reveal_prompt_preview"

  def prompt_manifest_panel(assigns) do
    assigns =
      assigns
      |> assign(:evidence, PromptEvidence.ensure(assigns.manifest))

    ~H"""
    <details
      class="rounded-md border border-base-300 bg-base-200/20 p-3 text-sm"
      open={@open}
      data-prompt-evidence={@evidence.id}
    >
      <summary class="cursor-pointer">
        <span class="inline-flex min-w-0 flex-wrap items-center gap-2 align-middle">
          <span class="font-semibold">{@evidence.summary.workflow_phase}</span>
          <span class={["badge badge-sm", prompt_format_badge_class(@evidence.summary.format_label)]}>
            {@evidence.summary.format_label}
          </span>
          <span class="text-xs text-base-content/60">
            {@evidence.summary.input_message_count} messages
          </span>
          <span class="font-mono text-xs text-base-content/60">
            {@evidence.summary.input_token_estimate} tokens
          </span>
          <span class={["badge badge-sm", prompt_budget_state_class(@evidence.budget.state)]}>
            {prompt_budget_state_label(@evidence.budget.state)}
          </span>
        </span>
      </summary>

      <dl class="mt-4 grid gap-3 md:grid-cols-2 xl:grid-cols-4">
        <.prompt_metric label="Attempt" value={@evidence.llm_attempt_id || "Unavailable"} />
        <.prompt_metric label="Prompt kind" value={@evidence.summary.prompt_kind} />
        <.prompt_metric label="Planner stage" value={@evidence.summary.planner_stage} />
        <.prompt_metric label="Variant" value={@evidence.summary.prompt_variant} />
        <.prompt_metric label="Selected layers" value={@evidence.summary.selected_layer_count} />
        <.prompt_metric label="Omitted layers" value={@evidence.summary.omitted_layer_count} />
        <.prompt_metric label="Source tokens" value={@evidence.summary.source_total_tokens} />
        <.prompt_metric label="Registry" value={@evidence.summary.registry_version} />
      </dl>

      <section class="mt-4 rounded-md border border-base-300 bg-base-100 p-3">
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h3 class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
              Budget utilization
            </h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Source totals reconcile when source tokens, layer totals, and input estimate match.
            </p>
          </div>
          <span class={["badge badge-sm", prompt_budget_state_class(@evidence.budget.state)]}>
            {prompt_budget_state_label(@evidence.budget.state)}
          </span>
        </div>
        <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
          <.prompt_metric
            label="Input estimate"
            value={"#{@evidence.budget.input_token_estimate} tokens"}
          />
          <.prompt_metric label="Layer total" value={"#{@evidence.budget.layer_total_tokens} tokens"} />
          <.prompt_metric
            label="Source total"
            value={"#{@evidence.budget.source_total_tokens} tokens"}
          />
          <.prompt_metric label="Hard cap" value={prompt_budget_cap(@evidence.budget)} />
        </dl>
        <div
          :if={@evidence.budget.utilization_percent}
          class="mt-3"
          role="meter"
          aria-label="Prompt budget utilization"
          aria-valuemin="0"
          aria-valuemax="100"
          aria-valuenow={@evidence.budget.utilization_percent}
        >
          <div class="h-2 overflow-hidden rounded-full bg-base-300">
            <div
              class="h-full rounded-full bg-primary"
              style={"width: #{@evidence.budget.utilization_percent}%"}
            />
          </div>
          <p class="mt-1 text-xs text-base-content/60">
            {@evidence.budget.utilization_percent}% of hard cap used.
          </p>
        </div>
      </section>

      <section :if={@evidence.diagnostics.source_tokens != []} class="mt-4">
        <h3 class="text-xs font-bold uppercase tracking-[0.08em] text-base-content/60">
          Source tokens
        </h3>
        <div class="mt-2 flex flex-wrap gap-2">
          <span
            :for={source <- @evidence.diagnostics.source_tokens}
            class="rounded-full border border-base-300 bg-base-100 px-2 py-1 font-mono text-xs"
          >
            {source.name}: {source.tokens}
          </span>
        </div>
      </section>

      <section
        :if={runtime_capabilities_present?(@evidence)}
        class="mt-4 rounded-md border border-info/25 bg-info/5 p-3"
        data-runtime-capabilities
      >
        <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <h3 class="text-xs font-bold uppercase tracking-[0.08em] text-info">
              Runtime capabilities
            </h3>
            <p class="mt-1 text-xs leading-5 text-base-content/65">
              Current tenant/runtime capability state advertised to the LLM. Unavailable means this runtime cannot do it now, not that the feature can never exist.
            </p>
          </div>
          <span class="badge badge-sm badge-info">
            {runtime_capability_value(@evidence, :tool_count)} tools
          </span>
        </div>
        <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-3">
          <.prompt_metric
            label="Available"
            value={runtime_capability_value(@evidence, :available_capability_count)}
          />
          <.prompt_metric
            label="Current gaps"
            value={runtime_capability_value(@evidence, :currently_unavailable_count)}
          />
          <.prompt_metric
            label="Security boundaries"
            value={runtime_capability_value(@evidence, :never_allowed_count)}
          />
        </dl>
        <div class="mt-3 grid gap-3 lg:grid-cols-3">
          <.runtime_capability_pills
            label="Available"
            ids={runtime_capability_ids(@evidence, :available)}
          />
          <.runtime_capability_pills
            label="Currently unavailable"
            ids={runtime_capability_ids(@evidence, :currently_unavailable)}
          />
          <.runtime_capability_pills
            label="Never allowed"
            ids={runtime_capability_ids(@evidence, :never_allowed)}
          />
        </div>
      </section>

      <section
        :if={@evidence.omitted_layers != []}
        class="mt-4 rounded-md border border-warning/30 bg-warning/10 p-3"
      >
        <h3 class="text-xs font-bold uppercase tracking-[0.08em] text-warning">
          Omitted layers
        </h3>
        <ul class="mt-2 space-y-2 text-xs">
          <li :for={layer <- @evidence.omitted_layers}>
            <span class="font-semibold">{layer.name}</span>
            <span class="text-base-content/65">
              · {layer.token_estimate} tokens · {layer.explanation}
            </span>
          </li>
        </ul>
      </section>

      <div class="mt-4 space-y-3">
        <section
          :for={{layer, layer_index} <- Enum.with_index(@evidence.layers)}
          class="rounded-md border border-base-300 bg-base-100 p-3"
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
            <div class="min-w-0">
              <h3 class="break-words text-xs font-semibold uppercase text-base-content/60">
                {layer.name}
              </h3>
              <p class="mt-1 text-xs text-base-content/60">
                {layer.message_count} messages · {layer.token_estimate} tokens · {layer.tier} · {layer.owner}
              </p>
            </div>
            <span class={["badge badge-sm", prompt_format_badge_class(layer.format_label)]}>
              {layer.format_label}
            </span>
          </div>

          <div class="mt-3 space-y-2">
            <details
              :for={{message, message_index} <- Enum.with_index(layer.messages)}
              class="rounded-md bg-base-200/40"
              open
            >
              <% copy_id = prompt_message_copy_id(@id_prefix, @evidence, layer_index, message_index) %>
              <summary class="cursor-pointer px-3 py-2 text-xs">
                <span class="inline-flex min-w-0 flex-wrap items-center gap-2 align-middle">
                  <span class="font-semibold uppercase text-base-content/60">
                    {message.role}
                  </span>
                  <span class={["badge badge-sm", prompt_format_badge_class(message.format_label)]}>
                    {message.format_label}
                  </span>
                  <span class="font-mono text-base-content/50">
                    {message.token_estimate} tokens
                  </span>
                  <span
                    :if={message.content_sha256_short != "unavailable"}
                    class="font-mono text-base-content/50"
                  >
                    sha={message.content_sha256_short}
                  </span>
                </span>
              </summary>
              <div class="border-t border-base-300/70 p-3">
                <% preview_key = PromptPreview.key(@evidence, layer, message) %>
                <% preview = Map.get(@prompt_previews, preview_key) %>
                <% preview_copy_id =
                  prompt_preview_copy_id(@id_prefix, @evidence, layer_index, message_index) %>
                <div class="mb-2 flex flex-wrap justify-end gap-2">
                  <button
                    :if={@reveal_enabled && @reveal_event && message.preview[:revealable?]}
                    type="button"
                    class="btn btn-outline btn-xs"
                    aria-label={"Reveal #{message.role} prompt preview"}
                    phx-click={
                      Phoenix.LiveView.JS.push(@reveal_event,
                        value: %{
                          evidence_id: @evidence.id,
                          layer_index: layer.index,
                          message_index: message.index
                        }
                      )
                    }
                  >
                    <.icon name="hero-eye" class="size-4" /> Reveal preview
                  </button>
                  <button
                    type="button"
                    class="btn btn-ghost btn-xs"
                    aria-label={"Copy #{message.role} prompt evidence"}
                    data-copy-control
                    phx-click={Phoenix.LiveView.JS.dispatch("aapv:copy", detail: %{target: copy_id})}
                  >
                    Copy
                  </button>
                  <span
                    id={"#{copy_id}-copy-status"}
                    class="sr-only"
                    aria-live="polite"
                    aria-atomic="true"
                    data-copy-status-for={copy_id}
                  />
                </div>
                <div class="mb-2 flex flex-wrap items-center gap-2 text-xs">
                  <span class={["badge badge-sm", prompt_preview_state_class(message.preview.state)]}>
                    {message.preview.label}
                  </span>
                  <span class="text-base-content/60">{message.preview.copy}</span>
                </div>
                <pre
                  id={copy_id}
                  class="max-h-[28rem] overflow-y-auto overflow-x-hidden whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs leading-relaxed"
                  data-safe-evidence-format={message.representation.format}
                >{message.representation.content}</pre>
                <section
                  :if={preview}
                  class="mt-3 rounded-md border border-warning/30 bg-warning/5 p-3"
                  data-prompt-preview={preview.key}
                  data-prompt-preview-state={preview.state}
                >
                  <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
                    <div>
                      <p class="text-xs font-bold uppercase tracking-[0.08em] text-warning">
                        Owner prompt preview
                      </p>
                      <p class="mt-1 text-xs leading-5 text-base-content/65">
                        {preview.copy_policy}
                      </p>
                    </div>
                    <div class="flex flex-wrap items-center gap-2">
                      <span class={["badge badge-sm", prompt_preview_state_class(preview.state)]}>
                        {preview.label}
                      </span>
                      <button
                        :if={preview[:copyable?]}
                        type="button"
                        class="btn btn-ghost btn-xs"
                        aria-label={"Copy #{message.role} revealed prompt preview"}
                        title="Copy revealed prompt preview"
                        data-copy-control
                        phx-click={
                          Phoenix.LiveView.JS.dispatch("aapv:copy",
                            detail: %{target: preview_copy_id}
                          )
                        }
                      >
                        <.icon name="hero-clipboard" class="size-4" /> Copy
                      </button>
                      <span
                        :if={preview[:copyable?]}
                        id={"#{preview_copy_id}-copy-status"}
                        class="sr-only"
                        aria-live="polite"
                        aria-atomic="true"
                        data-copy-status-for={preview_copy_id}
                      />
                    </div>
                  </div>
                  <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
                    <.prompt_metric label="Source" value={preview.source_label} />
                    <.prompt_metric label="Characters" value={preview.character_count} />
                    <.prompt_metric
                      label="Hash match"
                      value={prompt_preview_match(preview[:content_sha256_matches?])}
                    />
                    <.prompt_metric
                      label="Version match"
                      value={prompt_preview_match(preview[:layer_version_matches?])}
                    />
                  </dl>
                  <ul :if={preview.warnings != []} class="mt-3 space-y-1 text-xs text-base-content/65">
                    <li :for={warning <- preview.warnings}>{warning}</li>
                  </ul>
                  <pre
                    :if={preview[:available?]}
                    id={preview_copy_id}
                    class="mt-3 max-h-[32rem] overflow-y-auto overflow-x-hidden whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs leading-relaxed"
                  >{preview.content}</pre>
                  <p :if={!preview[:available?]} class="mt-3 text-xs text-base-content/65">
                    No prompt text was reconstructed for this layer.
                  </p>
                </section>
              </div>
            </details>
            <p :if={layer.messages == []} class="text-xs text-base-content/60">
              No messages in this layer.
            </p>
          </div>
        </section>
        <p :if={@evidence.layers == []} class="text-xs text-base-content/60">
          No prompt layers were recorded for this manifest.
        </p>
      </div>

      <details class="mt-4 rounded-md bg-base-100 p-3">
        <summary class="cursor-pointer text-xs font-semibold uppercase text-base-content/60">
          Raw safe prompt evidence metadata
        </summary>
        <pre class="mt-3 max-h-80 overflow-y-auto overflow-x-hidden whitespace-pre-wrap break-words rounded-md bg-base-200/40 p-3 text-xs">{safe_json(@evidence.raw_safe_metadata)}</pre>
      </details>
    </details>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp prompt_metric(assigns) do
    ~H"""
    <div>
      <dt class="text-base-content/60">{@label}</dt>
      <dd class="break-words font-medium">{prompt_display(@value)}</dd>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :percent, :integer, default: nil
  attr :tone, :atom, default: :neutral

  defp meter_bar(assigns) do
    ~H"""
    <div class="mt-3">
      <div
        :if={is_integer(@percent)}
        id={@id}
        role="meter"
        aria-label={@label}
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@percent}
      >
        <div class="h-2 overflow-hidden rounded-full bg-base-300">
          <div
            class={["h-full rounded-full", budget_meter_fill_class(@tone)]}
            style={"width: #{budget_meter_width(@percent)}%"}
          />
        </div>
        <p class="mt-1 text-xs text-base-content/60">{@percent}%</p>
      </div>
      <p :if={!is_integer(@percent)} class="text-xs text-base-content/60">
        Meter unavailable until threshold and token counters are recorded.
      </p>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp budget_kv(assigns) do
    ~H"""
    <div>
      <dt class="text-base-content/60">{@label}</dt>
      <dd class="break-words font-medium">{@value}</dd>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :ids, :list, required: true

  defp runtime_capability_pills(assigns) do
    ~H"""
    <div>
      <p class="text-xs font-semibold text-base-content/60">{@label}</p>
      <div :if={@ids != []} class="mt-2 flex flex-wrap gap-1.5">
        <span
          :for={id <- @ids}
          class="rounded-full border border-base-300 bg-base-100 px-2 py-1 font-mono text-[0.6875rem]"
        >
          {id}
        </span>
      </div>
      <p :if={@ids == []} class="mt-2 text-xs text-base-content/55">None recorded.</p>
    </div>
    """
  end

  def format_datetime(nil), do: "-"

  def format_datetime(%DateTime{} = datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")
  end

  def format_datetime(%NaiveDateTime{} = datetime) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> format_datetime()
  end

  def format_money_micros(nil), do: "$0.0000"

  def format_money_micros(micros),
    do: "$#{:erlang.float_to_binary(micros / 1_000_000, decimals: 4)}"

  defp budget_context_state(:healthy), do: "Healthy"
  defp budget_context_state(:watch), do: "Watch"
  defp budget_context_state(:compaction_due), do: "Compaction due"
  defp budget_context_state(_state), do: "Unknown"

  defp budget_context_tone(:healthy), do: :success
  defp budget_context_tone(:watch), do: :warning
  defp budget_context_tone(:compaction_due), do: :error
  defp budget_context_tone(_state), do: :neutral

  defp budget_spend_tone(percent) when is_integer(percent) and percent >= 50, do: :error
  defp budget_spend_tone(percent) when is_integer(percent) and percent >= 20, do: :warning
  defp budget_spend_tone(percent) when is_integer(percent), do: :success
  defp budget_spend_tone(_percent), do: :neutral

  defp budget_cost_basis(:provider_actual_available), do: "Provider actual"
  defp budget_cost_basis("provider_actual_available"), do: "Provider actual"
  defp budget_cost_basis(:local_estimate_only), do: "Local estimate"
  defp budget_cost_basis("local_estimate_only"), do: "Local estimate"
  defp budget_cost_basis(_basis), do: "No spend"

  defp budget_tokens(value) when is_integer(value), do: "#{value} tokens"
  defp budget_tokens(value) when is_binary(value) and value != "", do: "#{value} tokens"
  defp budget_tokens(_value), do: "Unavailable"

  defp budget_number(value) when is_integer(value), do: Integer.to_string(value)
  defp budget_number(value) when is_binary(value) and value != "", do: value
  defp budget_number(_value), do: "0"

  defp budget_percent(value) when is_integer(value), do: "#{value}%"
  defp budget_percent(_value), do: "Unavailable"

  defp budget_meter_width(percent) when is_integer(percent), do: percent |> max(0) |> min(100)
  defp budget_meter_width(_percent), do: 0

  defp budget_meter_fill_class(:success), do: "bg-success"
  defp budget_meter_fill_class(:warning), do: "bg-warning"
  defp budget_meter_fill_class(:error), do: "bg-error"
  defp budget_meter_fill_class(:info), do: "bg-info"
  defp budget_meter_fill_class(_tone), do: "bg-base-content/45"

  def safe_json(value) do
    value
    |> JSONSanitizer.sanitize()
    |> Jason.encode!(pretty: true)
  end

  def parse_json_map(""), do: {:ok, %{}}

  def parse_json_map(value) when is_binary(value) do
    with {:ok, decoded} when is_map(decoded) <- Jason.decode(value) do
      {:ok, decoded}
    else
      {:ok, _other} -> {:error, :not_a_map}
      {:error, _reason} -> {:error, :invalid_json}
    end
  end

  def parse_json_map(_value), do: {:ok, %{}}

  def parse_scopes(value) when is_binary(value) do
    value
    |> String.split([",", "\n"], trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  def total_count(counts) when is_map(counts) do
    counts
    |> Map.values()
    |> Enum.sum()
  end

  def total_count(_counts), do: 0

  defp workflow_snapshot_phase(%{phase: "tool_orchestrator"}), do: "Tool orchestrator"
  defp workflow_snapshot_phase(%{phase: "final_answer"}), do: "Final answer"
  defp workflow_snapshot_phase(%{phase: "planner"}), do: "Planner"
  defp workflow_snapshot_phase(%{phase: phase}) when is_binary(phase), do: phase
  defp workflow_snapshot_phase(_snapshot), do: "Workflow state"

  defp workflow_snapshot_metric(nil), do: "-"
  defp workflow_snapshot_metric(""), do: "-"
  defp workflow_snapshot_metric(value) when is_boolean(value), do: to_string(value)
  defp workflow_snapshot_metric(value) when is_integer(value), do: to_string(value)
  defp workflow_snapshot_metric(value), do: to_string(value)

  defp workflow_snapshot_counts(snapshot) do
    [
      count_label("candidates", Map.get(snapshot, :candidate_count)),
      count_label("matched", Map.get(snapshot, :matched_count)),
      count_label("filtered", Map.get(snapshot, :filtered_count)),
      count_label("failed", Map.get(snapshot, :failed_tool_count))
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> "-"
      labels -> Enum.join(labels, " · ")
    end
  end

  defp count_label(_label, nil), do: nil
  defp count_label(label, value), do: "#{value} #{label}"

  defp workflow_snapshot_limitations(%{limitations: limitations}) when is_list(limitations),
    do: limitations

  defp workflow_snapshot_limitations(_snapshot), do: []

  defp prompt_display(nil), do: "Unavailable"
  defp prompt_display(""), do: "Unavailable"
  defp prompt_display("unavailable"), do: "Unavailable"

  defp prompt_display(value) when is_atom(value),
    do: value |> to_string() |> String.replace("_", " ")

  defp prompt_display(value), do: to_string(value)

  defp prompt_budget_state_label(:reconciled), do: "Reconciled"
  defp prompt_budget_state_label(:mismatch), do: "Mismatch"
  defp prompt_budget_state_label(:unavailable), do: "Unavailable"
  defp prompt_budget_state_label(value), do: prompt_display(value)

  defp prompt_budget_state_class(:reconciled), do: "badge-success"
  defp prompt_budget_state_class(:mismatch), do: "badge-warning"
  defp prompt_budget_state_class(:unavailable), do: "badge-ghost"
  defp prompt_budget_state_class(_state), do: "badge-neutral"

  defp prompt_budget_cap(%{hard_input_cap_tokens: nil}), do: "Unavailable"
  defp prompt_budget_cap(%{hard_input_cap_tokens: cap}), do: "#{cap} tokens"

  defp runtime_capabilities_present?(evidence) do
    evidence
    |> runtime_capabilities()
    |> Map.get(:layer_count, 0)
    |> Kernel.>(0)
  end

  defp runtime_capability_value(evidence, key) do
    evidence
    |> runtime_capabilities()
    |> Map.get(key, 0)
  end

  defp runtime_capability_ids(evidence, :available),
    do: evidence |> runtime_capabilities() |> Map.get(:available_capability_ids, [])

  defp runtime_capability_ids(evidence, :currently_unavailable),
    do: evidence |> runtime_capabilities() |> Map.get(:currently_unavailable_ids, [])

  defp runtime_capability_ids(evidence, :never_allowed),
    do: evidence |> runtime_capabilities() |> Map.get(:never_allowed_ids, [])

  defp runtime_capabilities(evidence) when is_map(evidence) do
    evidence
    |> Map.get(:diagnostics, %{})
    |> Map.get(:runtime_capabilities, %{})
  end

  defp runtime_capabilities(_evidence), do: %{}

  defp prompt_format_badge_class("XML"), do: "badge-info"
  defp prompt_format_badge_class("JSON"), do: "badge-success"
  defp prompt_format_badge_class("TEXT"), do: "badge-neutral"
  defp prompt_format_badge_class("Markdown"), do: "badge-neutral"
  defp prompt_format_badge_class("MIXED"), do: "badge-warning"
  defp prompt_format_badge_class("EMPTY"), do: "badge-ghost"
  defp prompt_format_badge_class(_format), do: "badge-neutral"

  defp prompt_preview_state_class(:deterministic_exact), do: "badge-success"
  defp prompt_preview_state_class(:deterministic_current_registry), do: "badge-warning"
  defp prompt_preview_state_class(:redacted_preview), do: "badge-info"
  defp prompt_preview_state_class(:hash_only_unavailable), do: "badge-ghost"
  defp prompt_preview_state_class(:not_reconstructable), do: "badge-neutral"
  defp prompt_preview_state_class(_state), do: "badge-neutral"

  defp prompt_preview_match(true), do: "yes"
  defp prompt_preview_match(false), do: "no"
  defp prompt_preview_match(_value), do: "n/a"

  defp prompt_message_copy_id(id_prefix, evidence, layer_index, message_index) do
    [id_prefix, Map.get(evidence, :id, "unpersisted"), layer_index, message_index]
    |> Enum.map(&dom_token/1)
    |> Enum.join("-")
  end

  defp prompt_preview_copy_id(id_prefix, evidence, layer_index, message_index) do
    prompt_message_copy_id(id_prefix, evidence, layer_index, message_index) <> "-preview"
  end

  defp dom_token(value) do
    value
    |> to_string()
    |> String.replace(~r/[^A-Za-z0-9_-]+/, "-")
    |> String.trim("-")
    |> case do
      "" -> "node"
      token -> token
    end
  end

  defp presentation_value(map, key, default \\ nil)

  defp presentation_value(map, key, default) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, nil} -> Map.get(map, to_string(key), default)
      {:ok, value} -> value
      :error -> Map.get(map, to_string(key), default)
    end
  end

  defp presentation_value(_map, _key, default), do: default

  defp humanize_status(nil), do: "Unknown"

  defp humanize_status(value) do
    value
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp status_tone(value) do
    case to_string(value || "") do
      value
      when value in [
             "active",
             "succeeded",
             "ready",
             "available",
             "healthy",
             "recovered",
             "low"
           ] ->
        :success

      value
      when value in [
             "disabled",
             "deleted",
             "revoked",
             "failed",
             "critical",
             "unrecovered",
             "discarded",
             "high"
           ] ->
        :error

      value
      when value in [
             "pending",
             "running",
             "retryable",
             "started",
             "retrying",
             "warning",
             "attention",
             "degraded",
             "mixed",
             "medium"
           ] ->
        :warning

      value when value in ["info", "diagnostics", "raw_safe"] ->
        :info

      _value ->
        :neutral
    end
  end

  defp status_tone_class(:success),
    do: "border-success/35 bg-success/10 text-base-content"

  defp status_tone_class(:warning),
    do: "border-warning/45 bg-warning/10 text-base-content"

  defp status_tone_class(:error), do: "border-error/40 bg-error/10 text-base-content"
  defp status_tone_class(:info), do: "border-info/40 bg-info/10 text-base-content"
  defp status_tone_class(:neutral), do: "border-base-300 bg-base-200 text-base-content/75"
  defp status_tone_class(_tone), do: status_tone_class(:neutral)

  defp status_dot_class(:success), do: "bg-success"
  defp status_dot_class(:warning), do: "bg-warning"
  defp status_dot_class(:error), do: "bg-error"
  defp status_dot_class(:info), do: "bg-info"
  defp status_dot_class(:neutral), do: "bg-base-content/45"
  defp status_dot_class(_tone), do: status_dot_class(:neutral)

  defp evidence_presentation("diagnostics") do
    %{
      label: "Diagnostics",
      description: "Sanitized operational diagnostics and evidence references.",
      icon: "hero-magnifying-glass"
    }
  end

  defp evidence_presentation("raw_safe") do
    %{
      label: "Raw safe",
      description: "Recursively sanitized metadata with prohibited content removed.",
      icon: "hero-code-bracket"
    }
  end

  defp evidence_presentation(_level) do
    %{
      label: "Summary",
      description: "Aggregate and presentation-safe operational summary.",
      icon: "hero-chart-bar"
    }
  end

  defp recommendation_class(:warning),
    do: "border-warning/40 bg-warning/10 text-base-content"

  defp recommendation_class(:neutral), do: "border-base-300 bg-base-100 text-base-content"
  defp recommendation_class(:info), do: "border-info/35 bg-info/10 text-base-content"

  defp state_presentation(:loading) do
    %{icon: "hero-arrow-path", class: "border-info/35 bg-info/5"}
  end

  defp state_presentation(:warning) do
    %{icon: "hero-exclamation-triangle", class: "border-warning/45 bg-warning/10"}
  end

  defp state_presentation(:failure) do
    %{icon: "hero-x-circle", class: "border-error/45 bg-error/10"}
  end

  defp state_presentation(:degraded) do
    %{icon: "hero-signal-slash", class: "border-warning/45 bg-warning/10"}
  end

  defp state_presentation(:empty) do
    %{icon: "hero-inbox", class: "border-base-300 bg-base-100"}
  end

  defp safe_code_content(content, :json), do: safe_json(content)

  defp safe_code_content(content, :text) do
    content
    |> JSONSanitizer.sanitize()
    |> case do
      value when is_binary(value) -> value
      value -> inspect(value, pretty: true, limit: 200)
    end
  end
end
