defmodule AgenticAssistantPlatformVeWeb.Admin.Runtime.ModelsLive do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterValidationReport
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @status_filters [
    {"Validated", "validated"},
    {"Pending", "pending_validation"},
    {"Validating", "validating"},
    {"Failed", "validation_failed"},
    {"Discarded", "discarded"},
    {"Disabled", "disabled"},
    {"All", "all"}
  ]

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     socket
     |> AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI.initialize(session)
     |> assign(:page_title, "OpenRouter Models")
     |> assign(:status_filter, "validated")
     |> assign(:model_form, new_model_form())
     |> load_models()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(:status_filter, normalize_status_filter(params["status"]))
     |> load_models()}
  end

  @impl true
  def handle_event("provider:" <> event, params, socket),
    do:
      AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI.event(
        event,
        params,
        socket
      )

  def handle_event("validate_model", %{"model" => attrs}, socket) do
    {:noreply, assign(socket, :model_form, new_model_form(clean_model_attrs(attrs), :validate))}
  end

  def handle_event("create_model", %{"model" => attrs}, socket) do
    attrs = clean_model_attrs(attrs)
    normalized_model_id = attrs["model_id"]
    existed? = model_exists?(normalized_model_id)

    case OpenRouterCatalog.add_model(normalized_model_id, attrs) do
      {:ok, %OpenRouterModel{} = model} ->
        unless existed? do
          AdminAudit.record_socket(socket, "admin.openrouter_model.add",
            target_type: "open_router_model",
            target_id: model.id,
            metadata: %{model_id: model.model_id, status: model.status}
          )
        end

        flash =
          if existed?,
            do: "Model already exists with state #{status_label(model.status)}.",
            else: "Model queued for validation."

        {:noreply,
         socket
         |> put_flash(:info, flash)
         |> assign(:model_form, new_model_form())
         |> assign(:status_filter, model.status)
         |> push_patch(to: ~p"/admin/runtime/models?status=#{model.status}")
         |> load_models()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :model_form, to_form(changeset, as: :model))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Model could not be added.")}
    end
  end

  def handle_event("retry_model", %{"id" => id}, socket) do
    with {:ok, id} <- parse_id(id),
         {:ok, %OpenRouterModel{} = model} <- fetch_model(id),
         true <- retryable?(model),
         {:ok, _job} <- OpenRouterCatalog.enqueue_validation(model) do
      AdminAudit.record_socket(socket, "admin.openrouter_model.retry",
        target_type: "open_router_model",
        target_id: model.id,
        metadata: %{model_id: model.model_id, attempt_count: model.validation_attempt_count}
      )

      {:noreply,
       socket
       |> put_flash(:info, "Validation retry enqueued.")
       |> load_models()}
    else
      _reason ->
        {:noreply, put_flash(socket, :error, "Model is not eligible for retry.")}
    end
  end

  def handle_event("disable_model", %{"id" => id}, socket) do
    with {:ok, id} <- parse_id(id),
         {:ok, %OpenRouterModel{} = model} <- OpenRouterCatalog.disable_model(id) do
      AdminAudit.record_socket(socket, "admin.openrouter_model.disable",
        target_type: "open_router_model",
        target_id: model.id,
        metadata: %{model_id: model.model_id, status: model.status}
      )

      {:noreply,
       socket
       |> put_flash(:info, "Model disabled for tenant routing.")
       |> load_models()}
    else
      _reason ->
        {:noreply, put_flash(socket, :error, "Model could not be disabled.")}
    end
  end

  def handle_event("discard_model", %{"id" => id}, socket) do
    with {:ok, id} <- parse_id(id),
         {:ok, %OpenRouterModel{} = model} <- OpenRouterCatalog.discard_model(id) do
      AdminAudit.record_socket(socket, "admin.openrouter_model.discard",
        target_type: "open_router_model",
        target_id: model.id,
        metadata: %{model_id: model.model_id, status: model.status}
      )

      {:noreply,
       socket
       |> put_flash(:info, "Model discarded.")
       |> load_models()}
    else
      _reason ->
        {:noreply, put_flash(socket, :error, "Model could not be discarded.")}
    end
  end

  def handle_event("move_model", %{"id" => id, "direction" => direction}, socket) do
    with {:ok, id} <- parse_id(id),
         {:ok, ordered_ids} <- move_order(socket.assigns.validated_order, id, direction),
         {:ok, reordered} <- OpenRouterCatalog.reorder_validated_models(ordered_ids) do
      moved_model = Enum.find(reordered, &(&1.id == id))

      AdminAudit.record_socket(socket, "admin.openrouter_model.reorder",
        target_type: "open_router_model",
        target_id: id,
        metadata: %{
          model_id: moved_model && moved_model.model_id,
          direction: direction,
          route_count: length(reordered)
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Global OpenRouter order updated.")
       |> load_models()}
    else
      _reason ->
        {:noreply, put_flash(socket, :error, "Model order could not be changed.")}
    end
  end

  defp load_models(socket) do
    models =
      case socket.assigns.status_filter do
        "all" -> OpenRouterCatalog.list_models()
        status -> OpenRouterCatalog.list_models(status: status)
      end

    socket
    |> assign(:rows, Enum.map(models, &model_row/1))
    |> assign(:validated_order, OpenRouterCatalog.validated_models())
  end

  defp model_row(%OpenRouterModel{} = model) do
    endpoints = OpenRouterCatalog.list_provider_endpoints(model)
    latest_validation_run = OpenRouterCatalog.latest_validation_run(model)
    validation_report = OpenRouterValidationReport.build(model, latest_validation_run, endpoints)

    %{
      model: model,
      validation_report: validation_report,
      provider_endpoint_count: length(endpoints),
      eligible_provider_endpoint_count: Enum.count(endpoints, & &1.eligible)
    }
  end

  defp clean_model_attrs(attrs) when is_map(attrs) do
    %{
      "model_id" => OpenRouterModel.normalize_model_id(Map.get(attrs, "model_id", "")),
      "label" => blank_to_nil(Map.get(attrs, "label"))
    }
  end

  defp clean_model_attrs(_attrs), do: %{"model_id" => "", "label" => nil}

  defp new_model_form(attrs \\ %{}, action \\ nil) do
    attrs =
      %{
        "model_id" => "",
        "label" => nil,
        "status" => "pending_validation",
        "enabled" => true,
        "catalog_position" => 1,
        "validation_attempt_count" => 0,
        "currency" => "USD",
        "capabilities" => %{},
        "metadata" => %{}
      }
      |> Map.merge(Map.new(attrs))

    changeset =
      %OpenRouterModel{}
      |> OpenRouterModel.changeset(attrs)
      |> Map.put(:action, action)

    to_form(changeset, as: :model)
  end

  defp model_exists?(model_id) do
    match?({:ok, %OpenRouterModel{}}, OpenRouterCatalog.fetch_model_by_model_id(model_id))
  end

  defp normalize_status_filter(status) do
    allowed = Enum.map(@status_filters, &elem(&1, 1))
    if status in allowed, do: status, else: "validated"
  end

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> {:ok, id}
      _other -> {:error, :invalid_id}
    end
  end

  defp parse_id(_id), do: {:error, :invalid_id}

  defp fetch_model(id) do
    {:ok, OpenRouterCatalog.get_model!(id)}
  rescue
    Ecto.NoResultsError -> {:error, :not_found}
  end

  defp retryable?(%OpenRouterModel{} = model) do
    model.status == "validation_failed" and
      model.validation_attempt_count < OpenRouterCatalog.max_validation_attempts()
  end

  defp disableable?(%OpenRouterModel{} = model), do: model.status == "validated" and model.enabled

  defp discardable?(%OpenRouterModel{} = model),
    do: model.status in ["pending_validation", "validation_failed"]

  defp move_order(models, id, direction) when direction in ["up", "down"] do
    ids = Enum.map(models, & &1.id)
    index = Enum.find_index(ids, &(&1 == id))
    max_index = length(ids) - 1

    target_index =
      case {direction, index} do
        {"up", index} when is_integer(index) -> index - 1
        {"down", index} when is_integer(index) -> index + 1
        _other -> nil
      end

    if is_integer(index) and is_integer(target_index) and target_index >= 0 and
         target_index <= max_index do
      {:ok, swap_at(ids, index, target_index)}
    else
      {:error, :unchanged}
    end
  end

  defp move_order(_models, _id, _direction), do: {:error, :invalid_direction}

  defp swap_at(list, left_index, right_index) do
    left = Enum.at(list, left_index)
    right = Enum.at(list, right_index)

    list
    |> List.replace_at(left_index, right)
    |> List.replace_at(right_index, left)
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      value -> value
    end
  end

  defp blank_to_nil(_value), do: nil

  defp status_filter_options, do: @status_filters

  defp filter_class(current, value) do
    [
      "btn btn-sm",
      current == value && "btn-primary",
      current != value && "btn-ghost"
    ]
  end

  defp status_badge_class("validated"), do: "badge badge-success badge-sm"
  defp status_badge_class("pending_validation"), do: "badge badge-warning badge-sm"
  defp status_badge_class("validating"), do: "badge badge-warning badge-sm"
  defp status_badge_class("validation_failed"), do: "badge badge-error badge-sm"
  defp status_badge_class("discarded"), do: "badge badge-error badge-sm"
  defp status_badge_class("disabled"), do: "badge badge-neutral badge-sm"
  defp status_badge_class(_status), do: "badge badge-neutral badge-sm"

  defp status_label("pending_validation"), do: "pending validation"
  defp status_label("validation_failed"), do: "validation failed"
  defp status_label(status) when is_binary(status), do: String.replace(status, "_", " ")
  defp status_label(_status), do: "unknown"

  defp display_label(%OpenRouterModel{label: label})
       when is_binary(label) and label != "",
       do: label

  defp display_label(%OpenRouterModel{model_id: model_id}), do: model_id

  defp route_id(%OpenRouterModel{} = model), do: OpenRouterModel.route_id(model)

  defp endpoint_summary(%{
         validation_report: %{provider_ranking_summary: %{total_count: 0}}
       }),
       do: "-"

  defp endpoint_summary(%{
         validation_report: %{provider_ranking_summary: summary}
       }) do
    "#{summary.eligible_count}/#{summary.total_count} eligible"
  end

  defp endpoint_summary(%{provider_endpoint_count: 0}), do: "-"

  defp endpoint_summary(row) do
    "#{row.eligible_provider_endpoint_count}/#{row.provider_endpoint_count} eligible"
  end

  defp capability?(%OpenRouterModel{capabilities: capabilities}, capability)
       when is_map(capabilities) do
    Map.get(capabilities, capability) == true or
      Map.get(capabilities, to_string(capability)) == true
  end

  defp capability?(_model, _capability), do: false

  defp yes_no(true), do: "yes"
  defp yes_no(false), do: "no"
  defp yes_no(_value), do: "-"

  defp format_integer(nil), do: "-"
  defp format_integer(value) when is_integer(value), do: Integer.to_string(value)
  defp format_integer(value), do: to_string(value)

  defp eligibility_badge_class(true), do: "badge badge-success badge-sm"
  defp eligibility_badge_class(false), do: "badge badge-outline badge-sm"
  defp eligibility_label(true), do: "eligible"
  defp eligibility_label(false), do: "excluded"

  defp score_component_label(key) do
    key
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp format_score(nil), do: "-"
  defp format_score(""), do: "-"
  defp format_score(score), do: to_string(score)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_operator={@current_operator}
      current_path={@current_path}
      section={:admin}
    >
      <.admin_header
        title="OpenRouter models"
        subtitle="Global admission, validation state, and default route order"
      />

      <AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI.panel
        provider_scope={@provider_scope}
        provider_transport_ready={@provider_transport_ready}
        provider_scopes={@provider_scopes}
        provider_connections={@provider_connections}
        provider_authorize_url={@provider_authorize_url}
        provider_allowance={@provider_allowance}
      />

      <section class="grid min-w-0 gap-6 border-b border-base-300 pb-8 xl:grid-cols-[minmax(0,1fr)_380px]">
        <div class="min-w-0">
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Add model</h2>
            <p class="text-sm text-base-content/60">
              Use the OpenRouter model id without the route prefix, for example vendor/model-name.
            </p>
          </div>

          <.form
            :let={f}
            for={@model_form}
            phx-change="validate_model"
            phx-submit="create_model"
            class="mt-4 grid min-w-0 gap-3 md:grid-cols-[minmax(0,1fr)_minmax(0,260px)_auto]"
          >
            <.input
              field={f[:model_id]}
              label="Model id"
              placeholder="openai/gpt-oss-120b"
              autocomplete="off"
            />
            <.input
              field={f[:label]}
              label="Label"
              placeholder="Optional display label"
              autocomplete="off"
            />
            <button type="submit" class="btn btn-primary w-full md:mt-6 md:w-auto">
              Add
            </button>
          </.form>
        </div>

        <div
          id="global-openrouter-order"
          class="min-w-0 rounded-lg border border-base-300 bg-base-100 p-4"
        >
          <div class="flex flex-col gap-1">
            <h2 class="font-semibold">Global default route order</h2>
            <p class="text-sm text-base-content/60">
              Only validated enabled models are orderable.
            </p>
          </div>

          <ol class="mt-4 space-y-2">
            <li
              :for={{model, index} <- Enum.with_index(@validated_order)}
              class="flex min-w-0 items-center gap-2 rounded-md border border-base-300 bg-base-200/40 p-2"
            >
              <span class="badge badge-outline shrink-0">#{index + 1}</span>
              <div class="min-w-0 flex-1">
                <p class="truncate text-sm font-semibold">{display_label(model)}</p>
                <p class="truncate font-mono text-xs text-base-content/60">{route_id(model)}</p>
              </div>
              <div class="flex shrink-0 items-center gap-1">
                <button
                  type="button"
                  class="btn btn-ghost btn-sm"
                  title="Move up"
                  aria-label={"Move #{model.model_id} up"}
                  phx-click="move_model"
                  phx-value-id={model.id}
                  phx-value-direction="up"
                  disabled={index == 0}
                >
                  <.icon name="hero-arrow-up" class="size-4" />
                </button>
                <button
                  type="button"
                  class="btn btn-ghost btn-sm"
                  title="Move down"
                  aria-label={"Move #{model.model_id} down"}
                  phx-click="move_model"
                  phx-value-id={model.id}
                  phx-value-direction="down"
                  disabled={index == length(@validated_order) - 1}
                >
                  <.icon name="hero-arrow-down" class="size-4" />
                </button>
              </div>
            </li>
            <li :if={@validated_order == []} class="text-sm text-base-content/60">
              No validated models are available for ordering.
            </li>
          </ol>
        </div>
      </section>

      <section class="border-b border-base-300 pb-8" aria-labelledby="model-catalog-state-title">
        <div class="flex flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
          <div>
            <h2 id="model-catalog-state-title" class="font-semibold">Catalog state</h2>
            <p class="text-sm text-base-content/60">
              Validation records show safe summaries only.
            </p>
          </div>
          <nav class="flex flex-wrap gap-2" aria-label="Model status filters">
            <.link
              :for={{label, value} <- status_filter_options()}
              patch={~p"/admin/runtime/models?status=#{value}"}
              class={filter_class(@status_filter, value)}
            >
              {label}
            </.link>
          </nav>
        </div>
      </section>

      <section aria-labelledby="model-results-title">
        <h2 id="model-results-title" class="sr-only">Model results</h2>

        <div :if={@rows != []} class="grid gap-3 md:hidden">
          <article
            :for={row <- @rows}
            id={"openrouter-model-card-#{row.model.id}"}
            class="rounded-lg border border-base-300 bg-base-100 p-3"
            data-openrouter-model={row.model.id}
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h3 class="font-semibold">{display_label(row.model)}</h3>
                <p class="mt-1 break-all font-mono text-xs text-base-content/60">
                  {route_id(row.model)}
                </p>
              </div>
              <span class={status_badge_class(row.model.status)}>
                {status_label(row.model.status)}
              </span>
            </div>

            <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt class="text-xs text-base-content/55">Validation</dt>
                <dd class="mt-0.5 font-medium">
                  attempt {row.validation_report.attempt_count}/{OpenRouterCatalog.max_validation_attempts()}
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Providers</dt>
                <dd class="mt-0.5 font-medium">{endpoint_summary(row)}</dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Prompt pricing</dt>
                <dd class="mt-0.5 font-medium">
                  {format_money_micros(row.model.prompt_micros_per_million)}
                </dd>
              </div>
              <div>
                <dt class="text-xs text-base-content/55">Completion pricing</dt>
                <dd class="mt-0.5 font-medium">
                  {format_money_micros(row.model.completion_micros_per_million)}
                </dd>
              </div>
            </dl>

            <p :if={row.validation_report.failure_message} class="mt-3 text-sm text-error">
              {row.validation_report.failure_message}
            </p>
            <p
              :if={row.validation_report.failure_code}
              class="mt-1 break-all font-mono text-xs text-base-content/60"
            >
              {row.validation_report.failure_code}
            </p>

            <details class="mt-3 rounded-md border border-base-300 bg-base-200/40 open:bg-base-100">
              <summary class="flex min-h-11 cursor-pointer list-none items-center justify-between gap-3 px-3 py-2">
                <span class="text-sm font-medium">Provider ranking</span>
                <span class="badge badge-outline badge-sm">{endpoint_summary(row)}</span>
              </summary>
              <div class="space-y-3 border-t border-base-300 px-3 py-3 text-xs">
                <p
                  :if={row.validation_report.provider_score_summary == []}
                  class="text-base-content/60"
                >
                  No provider endpoint metadata.
                </p>
                <div
                  :for={provider <- row.validation_report.provider_score_summary}
                  class="border-b border-base-300/70 pb-3 last:border-b-0 last:pb-0"
                >
                  <div class="flex items-start justify-between gap-3">
                    <div class="min-w-0">
                      <p class="font-semibold">{provider.provider_name}</p>
                      <p class="break-all font-mono text-base-content/60">
                        {provider.provider_slug}
                      </p>
                    </div>
                    <span class={eligibility_badge_class(provider.eligible)}>
                      {eligibility_label(provider.eligible)}
                    </span>
                  </div>
                  <p :if={provider.eligibility_reason} class="mt-2 break-words">
                    {provider.eligibility_reason}
                  </p>
                </div>
              </div>
            </details>

            <div class="mt-3 flex flex-wrap gap-2">
              <button
                :if={retryable?(row.model)}
                type="button"
                class="btn btn-outline btn-sm"
                phx-click="retry_model"
                phx-value-id={row.model.id}
              >
                Retry
              </button>
              <button
                :if={disableable?(row.model)}
                type="button"
                class="btn btn-outline btn-sm"
                phx-click="disable_model"
                phx-value-id={row.model.id}
              >
                Disable
              </button>
              <button
                :if={discardable?(row.model)}
                type="button"
                class="btn btn-ghost btn-sm text-error"
                phx-click="discard_model"
                phx-value-id={row.model.id}
              >
                Discard
              </button>
            </div>
          </article>
        </div>

        <div
          :if={@rows != []}
          class="hidden overflow-x-auto rounded-lg border border-base-300 bg-base-100 md:block"
        >
          <table class="table table-sm">
            <thead>
              <tr>
                <th>Model</th>
                <th>Status</th>
                <th>Validation</th>
                <th>Capabilities</th>
                <th>Pricing</th>
                <th>Endpoints</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @rows} id={"openrouter-model-#{row.model.id}"}>
                <td class="min-w-72">
                  <p class="font-semibold">{display_label(row.model)}</p>
                  <p class="font-mono text-xs text-base-content/60">{route_id(row.model)}</p>
                </td>
                <td>
                  <div class="flex flex-col gap-1">
                    <span class={status_badge_class(row.model.status)}>
                      {status_label(row.model.status)}
                    </span>
                    <span class="text-xs text-base-content/60">
                      enabled: {yes_no(row.model.enabled)}
                    </span>
                  </div>
                </td>
                <td class="min-w-64">
                  <div class="space-y-2">
                    <p class="text-xs text-base-content/60">
                      attempt {row.validation_report.attempt_count}/{OpenRouterCatalog.max_validation_attempts()}
                    </p>
                    <p
                      :if={row.validation_report.failure_message}
                      class="max-w-96 text-sm text-error"
                    >
                      {row.validation_report.failure_message}
                    </p>
                    <p
                      :if={row.validation_report.failure_code}
                      class="font-mono text-xs text-base-content/60"
                    >
                      {row.validation_report.failure_code}
                    </p>
                    <div
                      :if={row.validation_report.steps != []}
                      class="flex max-w-96 flex-wrap gap-1"
                    >
                      <span
                        :for={step <- row.validation_report.steps}
                        class="badge badge-outline badge-sm"
                      >
                        {step.label}: {step.status}
                      </span>
                    </div>
                    <div
                      :if={row.validation_report.selected_provider_names != []}
                      class="flex max-w-96 flex-wrap gap-1 text-xs text-base-content/70"
                    >
                      <span class="text-base-content/60">selected</span>
                      <span
                        :for={provider <- row.validation_report.selected_provider_names}
                        class="badge badge-ghost badge-sm"
                      >
                        {provider}
                      </span>
                    </div>
                  </div>
                </td>
                <td class="min-w-52">
                  <div class="flex flex-wrap gap-1">
                    <span :if={capability?(row.model, :tools)} class="badge badge-sm">tools</span>
                    <span :if={capability?(row.model, :tool_choice)} class="badge badge-sm">
                      tool_choice
                    </span>
                    <span :if={capability?(row.model, :structured_outputs)} class="badge badge-sm">
                      schema
                    </span>
                    <span :if={capability?(row.model, :response_format)} class="badge badge-sm">
                      response_format
                    </span>
                    <span :if={row.model.capabilities == %{}} class="text-xs text-base-content/60">
                      pending
                    </span>
                  </div>
                  <p class="mt-2 text-xs text-base-content/60">
                    context {format_integer(row.model.context_length)}
                  </p>
                </td>
                <td class="min-w-44 text-xs">
                  <p>prompt {format_money_micros(row.model.prompt_micros_per_million)}</p>
                  <p>completion {format_money_micros(row.model.completion_micros_per_million)}</p>
                </td>
                <td class="min-w-80">
                  <details class="rounded-md border border-base-300 bg-base-200/40 open:bg-base-100">
                    <summary class="flex cursor-pointer list-none items-center justify-between gap-3 px-3 py-2">
                      <span class="text-sm font-medium">Provider ranking</span>
                      <span class="badge badge-outline badge-sm">{endpoint_summary(row)}</span>
                    </summary>
                    <div class="space-y-3 border-t border-base-300 px-3 py-3 text-xs">
                      <p
                        :if={row.validation_report.provider_score_summary == []}
                        class="text-base-content/60"
                      >
                        No provider endpoint metadata.
                      </p>
                      <div
                        :for={provider <- row.validation_report.provider_score_summary}
                        class="space-y-2 border-b border-base-300/70 pb-3 last:border-b-0 last:pb-0"
                      >
                        <div class="flex min-w-0 items-start justify-between gap-3">
                          <div class="min-w-0">
                            <p class="truncate font-semibold">{provider.provider_name}</p>
                            <p class="truncate font-mono text-base-content/60">
                              {provider.provider_slug}
                            </p>
                          </div>
                          <span class={eligibility_badge_class(provider.eligible)}>
                            {eligibility_label(provider.eligible)}
                          </span>
                        </div>

                        <div class="grid gap-2 sm:grid-cols-2">
                          <div>
                            <p class="text-base-content/50">Score</p>
                            <p class="font-mono">{format_score(provider.weighted_score)}</p>
                          </div>
                          <div>
                            <p class="text-base-content/50">P90 latency</p>
                            <p class="font-mono">
                              {format_integer(provider.metrics.latency_p90_ms)} ms
                            </p>
                          </div>
                          <div>
                            <p class="text-base-content/50">P90 throughput</p>
                            <p class="font-mono">
                              {format_score(provider.metrics.throughput_p90_tokens_per_second)}
                            </p>
                          </div>
                          <div>
                            <p class="text-base-content/50">Parameters</p>
                            <p class="break-words">
                              {Enum.join(provider.supported_parameters, ", ")}
                            </p>
                          </div>
                        </div>

                        <p :if={provider.eligibility_reason} class="break-words text-base-content/70">
                          {if provider.eligible, do: "Eligibility", else: "Exclusion"}: {provider.eligibility_reason}
                        </p>

                        <div :if={map_size(provider.score_components) > 0} class="space-y-1">
                          <p class="font-medium">Score components</p>
                          <div class="flex flex-wrap gap-1">
                            <span
                              :for={{key, value} <- provider.score_components}
                              class="badge badge-outline badge-sm"
                            >
                              {score_component_label(key)} {value}
                            </span>
                          </div>
                        </div>

                        <div :if={provider.missing_metrics != []} class="space-y-1">
                          <p class="font-medium text-warning">Missing metrics</p>
                          <div class="flex flex-wrap gap-1">
                            <span
                              :for={metric <- provider.missing_metrics}
                              class="badge badge-warning badge-outline badge-sm"
                            >
                              {metric}
                            </span>
                          </div>
                        </div>
                      </div>
                    </div>
                  </details>
                </td>
                <td class="min-w-40 text-right">
                  <div class="flex flex-wrap justify-end gap-2">
                    <button
                      :if={retryable?(row.model)}
                      type="button"
                      class="btn btn-outline btn-sm"
                      phx-click="retry_model"
                      phx-value-id={row.model.id}
                    >
                      Retry
                    </button>
                    <button
                      :if={disableable?(row.model)}
                      type="button"
                      class="btn btn-outline btn-sm"
                      phx-click="disable_model"
                      phx-value-id={row.model.id}
                    >
                      Disable
                    </button>
                    <button
                      :if={discardable?(row.model)}
                      type="button"
                      class="btn btn-ghost btn-sm text-error"
                      phx-click="discard_model"
                      phx-value-id={row.model.id}
                    >
                      Discard
                    </button>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <.state_panel
          :if={@rows == []}
          kind={:empty}
          title="No matching models"
          message="Choose another status filter or add a model for validation."
        />
      </section>
    </Layouts.app>
    """
  end
end
