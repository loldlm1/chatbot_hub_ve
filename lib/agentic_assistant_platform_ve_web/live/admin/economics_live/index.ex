defmodule AgenticAssistantPlatformVeWeb.Admin.EconomicsLive.Index do
  use AgenticAssistantPlatformVeWeb, :live_view

  import AgenticAssistantPlatformVeWeb.AdminComponents

  alias AgenticAssistantPlatformVe.Usage
  alias AgenticAssistantPlatformVe.Usage.EconomicsCalculator
  alias AgenticAssistantPlatformVe.Usage.Pricing
  alias AgenticAssistantPlatformVe.Usage.PricingScenario
  alias AgenticAssistantPlatformVeWeb.AdminAudit

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Economics")
     |> assign(:selected_scenario, default_scenario())
     |> load_workspace()}
  end

  @impl true
  def handle_event("calculate", %{"calculator" => attrs}, socket) do
    {:noreply, assign_workspace(socket, Map.merge(socket.assigns.workspace_attrs, attrs))}
  end

  def handle_event("load_scenario", %{"id" => id}, socket) do
    scenario = Usage.get_pricing_scenario!(id)

    {:noreply,
     socket
     |> assign(:selected_scenario, scenario)
     |> assign_workspace(workspace_attrs(scenario))}
  end

  def handle_event("new_scenario", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_scenario, nil)
     |> assign_workspace(default_workspace_attrs(Pricing.default_pricing()))}
  end

  def handle_event("save_scenario", %{"calculator" => attrs}, socket) do
    with attrs <- scenario_attrs(attrs),
         {:ok, scenario} <- persist_scenario(socket.assigns.selected_scenario, attrs) do
      AdminAudit.record_socket(socket, "admin.pricing_scenario.save",
        target_type: "usage_pricing_scenario",
        target_id: scenario.id,
        metadata: %{
          provider: scenario.provider,
          model: scenario.model,
          active: scenario.active
        }
      )

      {:noreply,
       socket
       |> put_flash(:info, "Pricing scenario saved.")
       |> assign(:selected_scenario, scenario)
       |> load_workspace(workspace_attrs(scenario))}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, "Pricing scenario could not be saved.")
         |> assign(:scenario_changeset, changeset)
         |> assign_workspace(attrs)}
    end
  end

  defp load_workspace(socket, attrs \\ nil) do
    pricing = Pricing.default_pricing()

    attrs =
      attrs || workspace_attrs(socket.assigns.selected_scenario) ||
        default_workspace_attrs(pricing)

    socket
    |> assign(:scenarios, Usage.list_pricing_scenarios())
    |> assign(:scenario_changeset, scenario_changeset(socket.assigns.selected_scenario, attrs))
    |> assign_workspace(attrs)
  end

  defp assign_workspace(socket, attrs) do
    attrs = normalize_workspace_attrs(attrs)

    pricing = %{
      "source" => "manual",
      "provider" => attrs["provider"],
      "model" => attrs["model"],
      "currency" => attrs["currency"],
      "input_micros_per_million" => EconomicsCalculator.input_micros(attrs),
      "output_micros_per_million" => EconomicsCalculator.output_micros(attrs)
    }

    calculator = Usage.calculator(attrs, pricing: pricing)

    socket
    |> assign(:workspace_attrs, attrs)
    |> assign(:calculator_form, to_form(attrs, as: :calculator))
    |> assign(:calculator, calculator)
  end

  defp default_scenario do
    Usage.list_pricing_scenarios()
    |> Enum.find(& &1.active)
  end

  defp default_workspace_attrs(pricing) do
    Usage.calculator_defaults(pricing: pricing)
    |> Map.merge(%{
      "name" => "",
      "provider" => pricing["provider"],
      "model" => pricing["model"],
      "currency" => pricing["currency"],
      "active" => false
    })
  end

  defp workspace_attrs(nil), do: nil

  defp workspace_attrs(%PricingScenario{} = scenario) do
    pricing = %{
      "provider" => scenario.provider,
      "model" => scenario.model,
      "currency" => scenario.currency,
      "input_micros_per_million" => scenario.input_micros_per_million,
      "output_micros_per_million" => scenario.output_micros_per_million,
      "margin_benefit_percent" => scenario.margin_benefit_percent
    }

    Usage.calculator_defaults(pricing: pricing)
    |> Map.merge(%{
      "name" => scenario.name,
      "provider" => scenario.provider,
      "model" => scenario.model,
      "currency" => scenario.currency,
      "active" => scenario.active
    })
  end

  defp normalize_workspace_attrs(attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
    defaults = default_workspace_attrs(Pricing.default_pricing())

    defaults
    |> Map.merge(attrs)
    |> Map.update!("active", &truthy?/1)
  end

  defp scenario_attrs(attrs) do
    attrs
    |> normalize_workspace_attrs()
    |> then(fn attrs ->
      attrs
      |> Map.take([
        "name",
        "provider",
        "model",
        "currency",
        "margin_benefit_percent",
        "active"
      ])
      |> Map.put("input_micros_per_million", EconomicsCalculator.input_micros(attrs))
      |> Map.put("output_micros_per_million", EconomicsCalculator.output_micros(attrs))
    end)
  end

  defp persist_scenario(nil, attrs), do: Usage.create_pricing_scenario(attrs)

  defp persist_scenario(%PricingScenario{} = scenario, attrs),
    do: Usage.update_pricing_scenario(scenario, attrs)

  defp scenario_changeset(nil, attrs),
    do: Usage.change_pricing_scenario(%PricingScenario{}, scenario_attrs(attrs))

  defp scenario_changeset(%PricingScenario{} = scenario, attrs),
    do: Usage.change_pricing_scenario(scenario, scenario_attrs(attrs))

  defp truthy?(value), do: value in [true, "true", "on", "1"]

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
        title="Economics calculator"
        subtitle="Global pricing scenarios and completed-turn cost modeling"
      >
        <:actions>
          <button class="btn btn-outline btn-sm" phx-click="new_scenario">New scenario</button>
        </:actions>
      </.admin_header>

      <div class="grid gap-6 border-b border-base-300 pb-8 lg:grid-cols-[minmax(0,1.45fr)_minmax(20rem,0.8fr)]">
        <section aria-labelledby="calculator-workspace-title">
          <div class="mb-4">
            <h2 id="calculator-workspace-title" class="font-semibold">
              Calculator workspace
            </h2>
            <p class="text-sm text-base-content/60">
              Defaults use all completed customer turns, including retries and compaction overhead.
            </p>
          </div>

          <.form
            for={@calculator_form}
            phx-change="calculate"
            phx-submit="save_scenario"
            class="space-y-4"
          >
            <div class="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
              <.input
                field={@calculator_form[:mean_input_tokens]}
                type="number"
                label="Mean input tokens"
                min="0"
              />
              <.input
                field={@calculator_form[:mean_output_tokens]}
                type="number"
                label="Mean output tokens"
                min="0"
              />
              <.input
                field={@calculator_form[:total_messages]}
                type="number"
                label="Total messages"
                min="0"
              />
              <.input
                field={@calculator_form[:input_price_per_million]}
                type="number"
                label="Input price / 1M tokens"
                min="0"
                step="0.00001"
              />
              <.input
                field={@calculator_form[:output_price_per_million]}
                type="number"
                label="Output price / 1M tokens"
                min="0"
                step="0.00001"
              />
              <.input
                field={@calculator_form[:margin_benefit_percent]}
                type="number"
                label="Margin benefit %"
                min="0"
                max="1000"
              />
            </div>

            <div class="grid gap-3 rounded-lg border border-base-300 bg-base-200/30 p-3 md:grid-cols-2 xl:grid-cols-4">
              <.input field={@calculator_form[:name]} label="Scenario name" />
              <.input field={@calculator_form[:provider]} label="Provider" />
              <.input field={@calculator_form[:model]} label="Model" />
              <.input field={@calculator_form[:currency]} label="Currency" />
              <.input
                field={@calculator_form[:active]}
                type="checkbox"
                label="Use for future snapshots"
              />
            </div>

            <div class="flex flex-col items-start gap-2 sm:flex-row sm:items-center">
              <button type="submit" class="btn btn-primary btn-sm w-full sm:w-auto">
                Save scenario
              </button>
              <span class="text-xs text-base-content/60">
                Saving updates the selected scenario in place.
              </span>
            </div>
          </.form>
        </section>

        <section
          class="border-t border-base-300 pt-6 lg:border-l lg:border-t-0 lg:pl-6 lg:pt-0"
          aria-labelledby="observed-baseline-title"
        >
          <div class="mb-4">
            <h2 id="observed-baseline-title" class="font-semibold">Observed baseline</h2>
            <p class="text-sm text-base-content/60">
              Completed native turns in the last 31 UTC days. Missing observations stay unavailable.
            </p>
          </div>
          <dl class="grid gap-3 sm:grid-cols-2">
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">Completed turns</dt>
              <dd class="mt-1 text-xl font-semibold">
                {@calculator.baseline.completed_message_count}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">Provider requests</dt>
              <dd class="mt-1 text-xl font-semibold">
                {@calculator.baseline.provider_request_count}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">
                Turns with incurred work
              </dt>
              <dd class="mt-1 text-xl font-semibold">
                {@calculator.baseline.incurred_message_count}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">
                Mean requests / turn
              </dt>
              <dd class="mt-1 text-xl font-semibold">
                {@calculator.baseline.averages.mean_provider_requests}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">
                Scenario estimate / turn
              </dt>
              <dd class="mt-1 text-xl font-semibold">
                {format_money_micros(@calculator.baseline.estimated_cost_per_message_micros)}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">
                Provider actual / turn
              </dt>
              <dd class="mt-1 text-xl font-semibold">
                {format_money_micros(@calculator.baseline.provider_actual_cost_per_message_micros)}
              </dd>
            </div>
            <div>
              <dt class="text-xs font-semibold uppercase text-base-content/60">
                Historical audit / turn
              </dt>
              <dd class="mt-1 text-xl font-semibold">
                {format_money_micros(@calculator.baseline.historical_cost_per_message_micros)}
              </dd>
            </div>
          </dl>
        </section>
      </div>

      <section class="border-b border-base-300 pb-8" aria-labelledby="scenario-result-title">
        <div class="mb-4">
          <h2 id="scenario-result-title" class="font-semibold">Scenario result</h2>
          <p class="text-sm text-base-content/60">
            Dynamic what-if projection. Historical attempt rows keep their own stored snapshot.
          </p>
        </div>
        <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <.stat label="Input tokens" value={@calculator.result.expected_input_tokens} />
          <.stat label="Output tokens" value={@calculator.result.expected_output_tokens} />
          <.stat
            label="Expected provider cost"
            value={format_money_micros(@calculator.result.expected_provider_cost_micros)}
          />
          <.stat label="Sell price" value={format_money_micros(@calculator.result.sell_price_micros)} />
          <.stat
            label="Expected benefit"
            value={format_money_micros(@calculator.result.expected_benefit_micros)}
          />
          <.stat
            label="Cost / message"
            value={format_money_micros(@calculator.result.cost_per_message_micros)}
          />
          <.stat
            label="Sell price / message"
            value={format_money_micros(@calculator.result.sell_price_per_message_micros)}
          />
        </div>
      </section>

      <div class="grid gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(24rem,0.85fr)]">
        <section aria-labelledby="plan-modeling-title">
          <div class="mb-4">
            <h2 id="plan-modeling-title" class="font-semibold">Plan modeling</h2>
            <p class="text-sm text-base-content/60">
              Suggested total messages for each monthly price at the current benefit target.
            </p>
          </div>
          <.form
            for={@calculator_form}
            phx-change="calculate"
            class="mb-4 grid gap-3 sm:grid-cols-3"
          >
            <.input
              field={@calculator_form[:starter_monthly_price]}
              type="number"
              label="Starter price"
              min="0"
              step="0.01"
            />
            <.input
              field={@calculator_form[:growth_monthly_price]}
              type="number"
              label="Growth price"
              min="0"
              step="0.01"
            />
            <.input
              field={@calculator_form[:pro_monthly_price]}
              type="number"
              label="Pro price"
              min="0"
              step="0.01"
            />
          </.form>
          <div class="grid gap-3 md:hidden">
            <article
              :for={row <- @calculator.result.tier_rows}
              class="rounded-lg border border-base-300 bg-base-100 p-3"
            >
              <div class="flex items-start justify-between gap-3">
                <h3 class="font-semibold">{row.tier}</h3>
                <span class="font-medium">{format_money_micros(row.monthly_price_micros)}</span>
              </div>
              <dl class="mt-3 grid grid-cols-2 gap-3 text-sm">
                <div>
                  <dt class="text-xs text-base-content/55">Total messages</dt>
                  <dd class="mt-0.5 font-medium">{row.total_messages || "needs data"}</dd>
                </div>
                <div>
                  <dt class="text-xs text-base-content/55">Provider cost at cap</dt>
                  <dd class="mt-0.5 font-medium">
                    {format_money_micros(row.provider_cost_at_cap_micros)}
                  </dd>
                </div>
                <div class="col-span-2">
                  <dt class="text-xs text-base-content/55">Expected benefit</dt>
                  <dd class="mt-0.5 font-medium">
                    {format_money_micros(row.expected_benefit_at_cap_micros)}
                  </dd>
                </div>
              </dl>
            </article>
          </div>
          <div class="hidden overflow-x-auto md:block">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>Tier</th>
                  <th>Price</th>
                  <th>Total messages</th>
                  <th>Provider cost at cap</th>
                  <th>Expected benefit</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @calculator.result.tier_rows}>
                  <td class="font-medium">{row.tier}</td>
                  <td>{format_money_micros(row.monthly_price_micros)}</td>
                  <td>{row.total_messages || "needs data"}</td>
                  <td>{format_money_micros(row.provider_cost_at_cap_micros)}</td>
                  <td>{format_money_micros(row.expected_benefit_at_cap_micros)}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section
          class="border-t border-base-300 pt-6 xl:border-l xl:border-t-0 xl:pl-6 xl:pt-0"
          aria-labelledby="saved-scenarios-title"
        >
          <div class="mb-4">
            <h2 id="saved-scenarios-title" class="font-semibold">Saved scenarios</h2>
            <p class="text-sm text-base-content/60">
              Global presets. Loading one changes the workspace, not historical attempt costs.
            </p>
          </div>
          <div class="space-y-2">
            <div
              :for={scenario <- @scenarios}
              class="flex items-start justify-between gap-3 rounded-lg border border-base-300 p-3"
            >
              <div>
                <p class="font-medium">{scenario.name}</p>
                <p class="text-xs text-base-content/60">
                  {scenario.provider}/{scenario.model}
                </p>
                <p class="mt-1 text-xs text-base-content/60">
                  {EconomicsCalculator.format_price_per_million(scenario.input_micros_per_million)} in · {EconomicsCalculator.format_price_per_million(
                    scenario.output_micros_per_million
                  )} out
                  · {scenario.margin_benefit_percent}% benefit
                </p>
              </div>
              <div class="flex flex-col items-end gap-2">
                <.badge value={if scenario.active, do: "active", else: "saved"} />
                <button
                  type="button"
                  class="btn btn-outline btn-sm"
                  phx-click="load_scenario"
                  phx-value-id={scenario.id}
                >
                  Load
                </button>
              </div>
            </div>
            <p :if={@scenarios == []} class="text-sm text-base-content/60">No scenarios saved.</p>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
