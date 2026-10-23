defmodule AgenticAssistantPlatformVeWeb.Admin.ConversationsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.Tenants

  @impl true
  def mount(%{"tenant_id" => tenant_id}, _session, socket) do
    tenant = Tenants.get_tenant!(tenant_id)

    {:ok,
     socket
     |> assign(:page_title, "Conversations")
     |> assign(:tenant, tenant)
     |> assign(:scope, Tenants.scope_for_tenant(tenant))
     |> assign(:filter_errors, %{})
     |> assign(:filters, %Filters{})
     |> assign(:filter_form, filter_form(%Filters{}))
     |> assign(:explorer, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {filters, errors} =
      case Filters.parse(params) do
        {:ok, filters} -> {filters, %{}}
        {:error, filters, errors} -> {filters, errors}
      end

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:filter_errors, errors)
     |> assign(:filter_form, filter_form(filters))
     |> assign(:explorer, AdminOperations.conversation_explorer(socket.assigns.scope, filters))}
  end

  @impl true
  def handle_event("filter", %{"filters" => params}, socket) do
    filters =
      case Filters.parse(params) do
        {:ok, filters} -> filters
        {:error, filters, _errors} -> filters
      end

    {:noreply, push_patch(socket, to: conversations_path(socket.assigns.tenant.id, filters))}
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
        title="Conversations"
        subtitle={@tenant.name <> " · native session discovery without message bodies"}
        back={~p"/admin/tenants/#{@tenant.id}"}
      />
      <.form for={@filter_form} phx-submit="filter" id="conversation-filters">
        <div class="grid gap-3 sm:grid-cols-3">
          <.input field={@filter_form[:id]} label="Session public ID" />
          <.input field={@filter_form[:from]} type="date" label="Active from UTC" />
          <.input field={@filter_form[:to]} type="date" label="Active to UTC" />
          <.input
            field={@filter_form[:status]}
            type="select"
            label="Session status"
            options={[{"All", ""}] ++ Enum.map(Filters.session_statuses(), &{&1, &1})}
          />
          <.input
            field={@filter_form[:outcome]}
            type="select"
            label="Turn outcome"
            options={[{"All", ""}] ++ Enum.map(Filters.outcomes(), &{&1, &1})}
          />
          <.input field={@filter_form[:model]} label="Contains a send using model" />
          <.input
            field={@filter_form[:sort]}
            type="select"
            label="Sort"
            options={[{"Recent", "recent"}, {"Oldest", "oldest"}]}
          />
        </div>
        <button class="btn btn-primary btn-sm" type="submit">Apply filters</button>
        <p :if={@filter_errors != %{}} role="alert">Invalid filters. Review the bounded values.</p>
      </.form>
      <div :if={@explorer} class="overflow-x-auto" data-conversation-explorer>
        <p>
          Page {@explorer.page.number}. Token and cost figures are known subtotals across each retained session, with coverage per actual send.
        </p>
        <table class="table">
          <thead>
            <tr>
              <th>Session</th>
              <th>Status</th>
              <th>Turns</th>
              <th>Actual sends</th>
              <th>Known input / output</th>
              <th>Known cost</th>
              <th>Input / output / cost coverage</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @explorer.rows}>
              <td>
                <.link navigate={
                  ~p"/admin/tenants/#{@tenant.id}/conversations/#{row.session_public_id}"
                }>
                  {row.session_public_id}
                </.link>
              </td>
              <td>{row.session_status}</td>
              <td>{row.turn_count}</td>
              <td>{row.dispatch_count}</td>
              <td>{row.known_input_tokens || "—"} / {row.known_output_tokens || "—"}</td>
              <td>{format_money_micros(row.known_cost_micros)}</td>
              <td>
                {row.input_coverage} / {row.output_coverage} / {row.cost_coverage} of {row.dispatch_count}
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@explorer.rows == []}>No matching conversations.</p>
        <.link
          :if={@explorer.page.number > 1}
          patch={conversations_path(@tenant.id, %{@filters | page: @filters.page - 1})}
          class="btn btn-ghost btn-sm"
        >
          Previous
        </.link>
        <.link
          :if={@explorer.page.has_more}
          patch={conversations_path(@tenant.id, %{@filters | page: @filters.page + 1})}
          class="btn btn-ghost btn-sm"
        >
          Next
        </.link>
      </div>
    </Layouts.app>
    """
  end

  defp filter_form(filters), do: to_form(Filters.to_query_params(filters), as: :filters)

  defp conversations_path(id, filters),
    do: ~p"/admin/tenants/#{id}/conversations?#{Filters.to_query_params(filters)}"
end
