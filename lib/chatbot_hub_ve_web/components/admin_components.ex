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

  attr :manifest, :map, required: true
  attr :id_prefix, :string, default: "prompt-manifest"
  attr :open, :boolean, default: true

  def prompt_manifest_panel(assigns) do
    assigns =
      assigns
      |> assign(:layers, prompt_manifest_layers(assigns.manifest))
      |> assign(:format_label, prompt_manifest_format_label(assigns.manifest))
      |> assign(:supporting_payload, prompt_manifest_supporting_payload(assigns.manifest))

    ~H"""
    <details class="rounded-md border border-base-300 bg-base-200/20 p-3 text-sm" open={@open}>
      <summary class="cursor-pointer">
        <span class="inline-flex min-w-0 flex-wrap items-center gap-2 align-middle">
          <span class="font-semibold">{prompt_manifest_value(@manifest, :workflow_phase)}</span>
          <span class="badge badge-sm badge-neutral">{@format_label}</span>
          <span class="text-xs text-base-content/60">
            {prompt_manifest_value(@manifest, :input_message_count)} messages
          </span>
          <span class="font-mono text-xs text-base-content/60">
            {prompt_manifest_value(@manifest, :input_token_estimate)} tokens
          </span>
        </span>
      </summary>

      <dl class="mt-3 grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-4">
        <div>
          <dt class="text-base-content/60">Attempt</dt>
          <dd>{prompt_manifest_value(@manifest, :llm_attempt_id)}</dd>
        </div>
        <div>
          <dt class="text-base-content/60">Prompt kind</dt>
          <dd class="break-words">{prompt_manifest_metadata(@manifest, "prompt_kind")}</dd>
        </div>
        <div>
          <dt class="text-base-content/60">Planner stage</dt>
          <dd class="break-words">{prompt_manifest_metadata(@manifest, "planner_stage")}</dd>
        </div>
        <div>
          <dt class="text-base-content/60">Variant</dt>
          <dd class="break-words">{prompt_manifest_metadata(@manifest, "prompt_variant")}</dd>
        </div>
      </dl>

      <div :if={prompt_source_tokens(@manifest) != []} class="mt-3">
        <p class="text-xs font-semibold uppercase text-base-content/60">Source tokens</p>
        <div class="mt-2 flex flex-wrap gap-2">
          <span
            :for={{name, tokens} <- prompt_source_tokens(@manifest)}
            class="rounded-full border border-base-300 bg-base-100 px-2 py-1 font-mono text-xs"
          >
            {name}: {tokens}
          </span>
        </div>
      </div>

      <div class="mt-4 space-y-3">
        <section
          :for={{layer, layer_index} <- Enum.with_index(@layers)}
          class="rounded-md border border-base-300 bg-base-100 p-3"
        >
          <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
            <div class="min-w-0">
              <h3 class="break-words text-xs font-semibold uppercase text-base-content/60">
                {prompt_layer_value(layer, "name")}
              </h3>
              <p class="mt-1 text-xs text-base-content/60">
                {length(prompt_layer_messages(layer))} messages · {prompt_layer_value(
                  layer,
                  "token_estimate"
                )} tokens
              </p>
            </div>
            <span class="badge badge-sm badge-neutral">{prompt_layer_format_label(layer)}</span>
          </div>

          <div class="mt-3 space-y-2">
            <details
              :for={{message, message_index} <- Enum.with_index(prompt_layer_messages(layer))}
              class="rounded-md bg-base-200/40"
              open
            >
              <% format = prompt_message_format(message, layer) %>
              <% message_payload = prompt_message_payload(message) %>
              <% copy_id = prompt_message_copy_id(@id_prefix, @manifest, layer_index, message_index) %>
              <summary class="cursor-pointer px-3 py-2 text-xs">
                <span class="inline-flex min-w-0 flex-wrap items-center gap-2 align-middle">
                  <span class="font-semibold uppercase text-base-content/60">
                    {prompt_message_role(message)}
                  </span>
                  <span class={["badge badge-sm", prompt_format_badge_class(format)]}>
                    {String.upcase(format)}
                  </span>
                  <span class="font-mono text-base-content/50">
                    {prompt_message_tokens(message)} tokens
                  </span>
                  <span
                    :if={prompt_message_hash(message) != "-"}
                    class="font-mono text-base-content/50"
                  >
                    sha={prompt_message_hash(message)}
                  </span>
                </span>
              </summary>
              <div class="border-t border-base-300/70 p-3">
                <div class="mb-2 flex justify-end">
                  <button
                    type="button"
                    class="btn btn-ghost btn-xs"
                    aria-label={"Copy #{prompt_message_role(message)} prompt metadata"}
                    phx-click={Phoenix.LiveView.JS.dispatch("chv:copy", detail: %{target: copy_id})}
                  >
                    Copy
                  </button>
                </div>
                <pre
                  id={copy_id}
                  class="max-h-[28rem] overflow-y-auto overflow-x-hidden whitespace-pre-wrap break-words rounded-md bg-base-100 p-3 text-xs leading-relaxed"
                >{safe_json(message_payload)}</pre>
              </div>
            </details>
            <p :if={prompt_layer_messages(layer) == []} class="text-xs text-base-content/60">
              No messages in this layer.
            </p>
          </div>
        </section>
        <p :if={@layers == []} class="text-xs text-base-content/60">
          No prompt layers were recorded for this manifest.
        </p>
      </div>

      <details :if={@supporting_payload != %{}} class="mt-4 rounded-md bg-base-100 p-3">
        <summary class="cursor-pointer text-xs font-semibold uppercase text-base-content/60">
          Manifest metadata JSON
        </summary>
        <pre class="mt-3 max-h-80 overflow-y-auto overflow-x-hidden whitespace-pre-wrap break-words rounded-md bg-base-200/40 p-3 text-xs">{safe_json(@supporting_payload)}</pre>
      </details>
    </details>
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

  defp prompt_manifest_layers(manifest) do
    manifest
    |> prompt_manifest_value(:layers, [])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
  end

  defp prompt_manifest_format_label(manifest) do
    formats =
      manifest
      |> prompt_manifest_layers()
      |> Enum.map(&prompt_layer_format_label/1)
      |> Enum.map(&String.downcase/1)
      |> Enum.reject(&(&1 in ["", "empty"]))
      |> Enum.uniq()

    case formats do
      [] -> "EMPTY"
      ["xml"] -> "XML"
      ["json"] -> "JSON"
      ["text"] -> "TEXT"
      _formats -> "MIXED"
    end
  end

  defp prompt_layer_format_label(layer) do
    formats =
      [
        prompt_layer_value(layer, "format", nil)
        | layer
          |> prompt_layer_messages()
          |> Enum.map(&prompt_message_format(&1, layer))
      ]
      |> Enum.reject(&(&1 in [nil, "", "empty"]))
      |> Enum.uniq()

    case formats do
      [] -> "EMPTY"
      ["xml"] -> "XML"
      ["json"] -> "JSON"
      ["json_schema"] -> "JSON"
      ["text"] -> "TEXT"
      _formats -> "MIXED"
    end
  end

  defp prompt_source_tokens(manifest) do
    manifest
    |> prompt_manifest_value(:source_tokens, %{})
    |> case do
      tokens when is_map(tokens) ->
        tokens
        |> Enum.sort_by(fn {name, _tokens} -> to_string(name) end)
        |> Enum.map(fn {name, tokens} -> {to_string(name), tokens} end)

      _other ->
        []
    end
  end

  defp prompt_manifest_supporting_payload(manifest) do
    [
      {"source_tokens", prompt_manifest_value(manifest, :source_tokens, %{})},
      {"metadata", prompt_manifest_value(manifest, :metadata, %{})},
      {"memory_snapshot", prompt_manifest_value(manifest, :memory_snapshot, %{})},
      {"summary_snapshot", prompt_manifest_value(manifest, :summary_snapshot, %{})},
      {"transcript_range", prompt_manifest_value(manifest, :transcript_range, %{})},
      {"recall", prompt_manifest_value(manifest, :recall, %{})},
      {"inserted_at", prompt_manifest_value(manifest, :inserted_at, nil)}
    ]
    |> Enum.reject(fn
      {_key, nil} -> true
      {_key, ""} -> true
      {_key, value} when value == %{} -> true
      {_key, value} when value == [] -> true
      _entry -> false
    end)
    |> Map.new()
  end

  defp prompt_manifest_metadata(manifest, key) do
    case prompt_manifest_value(manifest, :metadata, %{}) do
      metadata when is_map(metadata) -> map_value(metadata, key, "-")
      _other -> "-"
    end
  end

  defp prompt_manifest_value(manifest, key, default \\ "-")

  defp prompt_manifest_value(manifest, key, default) when is_map(manifest),
    do: map_value(manifest, key, default)

  defp prompt_manifest_value(_manifest, _key, default), do: default

  defp prompt_layer_value(layer, key, default \\ "-")

  defp prompt_layer_value(layer, key, default) when is_map(layer),
    do: map_value(layer, key, default)

  defp prompt_layer_value(_layer, _key, default), do: default

  defp prompt_layer_messages(layer) when is_map(layer) do
    layer
    |> prompt_layer_value("messages", [])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
  end

  defp prompt_layer_messages(_layer), do: []

  defp prompt_message_role(message) when is_map(message),
    do: map_value(message, "role", "message")

  defp prompt_message_role(_message), do: "message"

  defp prompt_message_format(message, layer) do
    case map_value(message, "format", prompt_layer_value(layer, "format", "")) do
      format when is_binary(format) and format != "" -> format
      _other -> message |> prompt_message_content() |> prompt_content_format()
    end
  end

  defp prompt_message_tokens(message) when is_map(message),
    do: map_value(message, "token_estimate", 0)

  defp prompt_message_tokens(_message), do: 0

  defp prompt_message_hash(message) when is_map(message) do
    message
    |> map_value("content_sha256", "-")
    |> case do
      hash when is_binary(hash) -> String.slice(hash, 0, 12)
      _other -> "-"
    end
  end

  defp prompt_message_hash(_message), do: "-"

  defp prompt_message_payload(message) when is_map(message) do
    message
    |> Map.drop(["content", :content])
    |> Map.drop(["prompt", :prompt, "raw_content", :raw_content, "raw_prompt", :raw_prompt])
  end

  defp prompt_message_payload(_message), do: %{}

  defp prompt_message_content(message) when is_map(message), do: map_value(message, "content", "")
  defp prompt_message_content(_message), do: ""

  defp prompt_content_format(content) when is_binary(content) do
    trimmed = String.trim_leading(content)

    cond do
      trimmed == "" ->
        "empty"

      json_text?(trimmed) ->
        "json"

      xml_text?(trimmed) ->
        "xml"

      true ->
        "text"
    end
  end

  defp prompt_format_badge_class("xml"), do: "badge-info"
  defp prompt_format_badge_class("json"), do: "badge-success"
  defp prompt_format_badge_class("json_schema"), do: "badge-success"
  defp prompt_format_badge_class("empty"), do: "badge-ghost"
  defp prompt_format_badge_class(_format), do: "badge-neutral"

  defp prompt_message_copy_id(id_prefix, manifest, layer_index, message_index) do
    manifest_id =
      manifest
      |> prompt_manifest_value(:id, "unpersisted")
      |> to_string()

    [id_prefix, manifest_id, layer_index, message_index]
    |> Enum.map(&dom_token/1)
    |> Enum.join("-")
  end

  defp json_text?(trimmed) do
    (String.starts_with?(trimmed, "{") || String.starts_with?(trimmed, "[")) &&
      match?({:ok, _decoded}, Jason.decode(trimmed))
  end

  defp xml_text?(trimmed) do
    String.starts_with?(trimmed, "<") &&
      Regex.match?(~r/^<\/?[A-Za-z_][A-Za-z0-9_.:-]*(\s|>|\/>)/, trimmed)
  end

  defp map_value(map, key, default) when is_map(map) do
    Map.get(map, key) || Map.get(map, to_string(key)) || default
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
