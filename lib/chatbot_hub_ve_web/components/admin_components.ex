defmodule ChatbotHubVeWeb.AdminComponents do
  use ChatbotHubVeWeb, :html

  alias ChatbotHubVe.Audit.JSONSanitizer

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :string, default: nil
  slot :actions

  def admin_header(assigns) do
    ~H"""
    <div class="flex flex-col gap-3 border-b border-base-300 pb-4 sm:flex-row sm:items-end sm:justify-between">
      <div>
        <.link
          :if={@back}
          navigate={@back}
          class="text-sm text-base-content/60 hover:text-base-content"
        >
          Back
        </.link>
        <h1 class="text-2xl font-semibold">{@title}</h1>
        <p :if={@subtitle} class="text-sm text-base-content/60">{@subtitle}</p>
      </div>
      <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :href, :string, default: nil

  def stat(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100 p-4">
      <p class="text-xs font-semibold uppercase text-base-content/60">{@label}</p>
      <p class="mt-2 text-2xl font-semibold">{@value}</p>
      <.link :if={@href} navigate={@href} class="mt-2 inline-block text-sm text-primary">Open</.link>
    </div>
    """
  end

  attr :value, :any, required: true

  def badge(assigns) do
    ~H"""
    <span class={["badge badge-sm", badge_class(@value)]}>{to_string(@value || "unknown")}</span>
    """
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
              navigate={~p"/admin/tenants/#{@tenant_id}/llm-attempts/#{snapshot.llm_attempt_id}"}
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

  defp badge_class(value) do
    case to_string(value || "") do
      value when value in ["active", "succeeded", "ready", "available"] ->
        "badge-success"

      value when value in ["disabled", "deleted", "revoked", "failed", "discarded"] ->
        "badge-error"

      value when value in ["pending", "running", "retryable", "started", "retrying"] ->
        "badge-warning"

      _value ->
        "badge-neutral"
    end
  end
end
