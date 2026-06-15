defmodule AgenticAssistantPlatformVe.Usage do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Integrations.Event, as: IntegrationEvent
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage.DailyRollup
  alias AgenticAssistantPlatformVe.Usage.EconomicsCalculator
  alias AgenticAssistantPlatformVe.Usage.Event
  alias AgenticAssistantPlatformVe.Usage.Pricing
  alias AgenticAssistantPlatformVe.Usage.PricingScenario

  @rollup_conflict_target [:tenant_id, :date, :event_type, :source, :status, :provider, :model]
  @default_margin_target 0.70
  @tier_prices %{
    "Starter" => 150_000_000,
    "Growth" => 300_000_000,
    "Pro" => 500_000_000
  }

  def record_event(%Scope{} = scope, attrs) when is_map(attrs) or is_list(attrs) do
    attrs =
      attrs
      |> Map.new()
      |> stringify_keys()
      |> Map.put("tenant_id", scope.tenant_id)
      |> Map.put_new("occurred_at", utc_now())
      |> normalize_defaults()

    %Event{}
    |> Event.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, event} ->
        emit_usage_telemetry(event)
        {:ok, event}

      {:error, changeset} = error ->
        if idempotency_conflict?(changeset) do
          {:ok,
           Repo.get_by(Event,
             tenant_id: scope.tenant_id,
             idempotency_key: attrs["idempotency_key"]
           )}
        else
          error
        end
    end
  end

  def record_message(%Scope{} = scope, %Message{} = message) do
    record_event(scope, %{
      event_type: "chat.message",
      source: "chat",
      status: "succeeded",
      occurred_at: message.inserted_at || utc_now(),
      idempotency_key: "chat_message:#{message.id}",
      reference_type: "chat_message",
      reference_id: message.id,
      message_count: 1,
      metadata: %{"role" => message.role}
    })
  end

  def record_llm_attempt(%Scope{} = scope, %Attempt{} = attempt) do
    upsert_event(scope, %{
      event_type: "llm.attempt",
      source: "llm",
      status: attempt_status(attempt),
      occurred_at: attempt.updated_at || attempt.inserted_at || utc_now(),
      idempotency_key: "llm_attempt:#{attempt.id}:#{attempt.status}",
      reference_type: "llm_attempt",
      reference_id: attempt.id,
      provider: attempt.provider,
      model: attempt.model,
      error_type: attempt.error_type,
      llm_attempt_count: 1,
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      estimated_cost_micros: attempt.estimated_cost_micros || 0,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros || 0,
      metadata: llm_attempt_usage_metadata(attempt)
    })
  end

  def record_retrieval(%Scope{} = scope, %RetrievalTrace{} = trace) do
    record_event(scope, %{
      event_type: "rag.retrieval",
      source: "rag",
      status: "succeeded",
      occurred_at: trace.inserted_at || utc_now(),
      idempotency_key: "rag_retrieval_trace:#{trace.id}",
      reference_type: "rag_retrieval_trace",
      reference_id: trace.id,
      reference_public_id: trace.public_id,
      retrieval_count: 1,
      metadata: %{
        "retrieval_mode" => trace.retrieval_mode,
        "result_count" => trace.result_count,
        "live_facts_status" => trace.live_facts_status
      }
    })
  end

  def record_integration_event(%Scope{} = scope, %IntegrationEvent{} = event) do
    record_event(scope, %{
      event_type: "integration.event",
      source: "integration",
      status: usage_status(event.status),
      occurred_at: event.received_at || event.inserted_at || utc_now(),
      idempotency_key: "integration_event:#{event.id}:#{event.status}",
      reference_type: "integration_event",
      reference_id: event.id,
      reference_public_id: event.public_id,
      integration_event_count: 1,
      error_type: event.error_code,
      metadata: %{
        "event_type" => event.event_type,
        "source" => event.source
      }
    })
  end

  def list_daily_rollups(%Scope{} = scope, opts \\ []) do
    DailyRollup
    |> where([rollup], rollup.tenant_id == ^scope.tenant_id)
    |> filter_rollups(opts)
    |> order_by([rollup], desc: rollup.date, asc: rollup.source, asc: rollup.event_type)
    |> limit(^Keyword.get(opts, :limit, 30))
    |> Repo.all()
  end

  def message_economics(%Scope{} = scope, opts \\ []) do
    attempts = where(Attempt, [attempt], attempt.tenant_id == ^scope.tenant_id)
    message_economics_from_query(attempts, opts)
  end

  def global_message_economics(opts \\ []) do
    message_economics_from_query(Attempt, opts)
  end

  def calculator_defaults(opts \\ []) do
    pricing = opts |> Keyword.get(:pricing, Pricing.default_pricing())
    economics = global_message_economics(pricing: pricing)
    EconomicsCalculator.default_inputs(economics.averages, pricing)
  end

  def calculator(attrs, opts \\ []) when is_map(attrs) do
    pricing = opts |> Keyword.get(:pricing, Pricing.default_pricing())
    defaults = calculator_defaults(pricing: pricing)
    attrs = Map.merge(defaults, stringify_keys(attrs))

    %{
      baseline: global_message_economics(pricing: pricing),
      pricing: pricing,
      result: EconomicsCalculator.calculate(attrs)
    }
  end

  def list_pricing_scenarios do
    PricingScenario
    |> order_by([scenario], asc: scenario.provider, asc: scenario.model, asc: scenario.name)
    |> Repo.all()
  end

  def get_pricing_scenario!(id), do: Repo.get!(PricingScenario, id)

  def change_pricing_scenario(%PricingScenario{} = scenario, attrs \\ %{}) do
    PricingScenario.changeset(scenario, attrs)
  end

  def create_pricing_scenario(attrs) do
    Repo.transaction(fn ->
      attrs = Map.new(attrs)
      maybe_deactivate_route_scenarios(attrs)

      %PricingScenario{}
      |> PricingScenario.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, scenario} -> scenario
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> unwrap_transaction()
  end

  def update_pricing_scenario(%PricingScenario{} = scenario, attrs) do
    Repo.transaction(fn ->
      attrs =
        scenario
        |> pricing_scenario_attrs()
        |> Map.merge(stringify_keys(attrs))

      maybe_deactivate_route_scenarios(attrs, scenario.id)

      scenario
      |> PricingScenario.changeset(attrs)
      |> Repo.update()
      |> case do
        {:ok, scenario} -> scenario
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> unwrap_transaction()
  end

  defp message_economics_from_query(queryable, opts) do
    pricing = pricing_assumptions(opts)
    margin_target = margin_target(opts)

    rows =
      queryable
      |> where([attempt], not is_nil(attempt.user_message_id))
      |> maybe_filter_attempts(opts)
      |> select([attempt], %{
        user_message_id: attempt.user_message_id,
        status: attempt.status,
        workflow_phase: fragment("?->>?", attempt.metadata, "workflow_phase"),
        input_tokens: attempt.input_tokens,
        output_tokens: attempt.output_tokens,
        estimated_cost_micros: attempt.estimated_cost_micros,
        provider_actual_cost_micros: attempt.provider_actual_cost_micros,
        usage_source: fragment("?->>?", attempt.metadata, "usage_source")
      })
      |> Repo.all()

    message_rows =
      rows
      |> Enum.group_by(& &1.user_message_id)
      |> Enum.map(fn {_user_message_id, attempts} -> message_usage_row(attempts, pricing) end)

    completed_rows = Enum.filter(message_rows, & &1.completed?)
    billable_rows = Enum.filter(message_rows, & &1.visible_billable?)

    averages = aggregate_usage(completed_rows)
    billable_averages = aggregate_usage(billable_rows)
    cost_per_message_micros = average_cost_micros(billable_rows, pricing)

    %{
      pricing: pricing,
      margin_target: margin_target,
      completed_message_count: length(completed_rows),
      visible_billable_message_count: length(billable_rows),
      provider_request_count: Enum.sum(Enum.map(completed_rows, & &1.provider_requests)),
      failed_provider_request_count:
        Enum.sum(Enum.map(completed_rows, & &1.failed_provider_requests)),
      compaction_request_count: Enum.sum(Enum.map(completed_rows, & &1.compaction_requests)),
      averages: averages,
      billable_averages: billable_averages,
      provider_actual_cost_per_message_micros: average_provider_actual_cost_micros(billable_rows),
      historical_cost_per_message_micros: average_historical_cost_micros(billable_rows, pricing),
      estimated_cost_per_message_micros: cost_per_message_micros,
      estimated_cost_samples: cost_samples(cost_per_message_micros),
      provider_actual_cost_samples:
        billable_rows
        |> average_provider_actual_cost_micros()
        |> cost_samples(),
      tiers: tier_rows(cost_per_message_micros, margin_target)
    }
  end

  def rollup_date(%Date{} = date, opts \\ []) do
    tenant_ids =
      case Keyword.get(opts, :tenant_id) do
        id when is_integer(id) ->
          [id]

        _other ->
          Tenants.list_tenants()
          |> Enum.map(& &1.id)
      end

    tenant_ids
    |> Enum.reduce_while({:ok, 0}, fn tenant_id, {:ok, count} ->
      case rollup_tenant_date(tenant_id, date) do
        {:ok, written} -> {:cont, {:ok, count + written}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  def rollup_tenant_date(%Scope{} = scope, date), do: rollup_tenant_date(scope.tenant_id, date)

  def rollup_tenant_date(tenant_id, %Date{} = date) when is_integer(tenant_id) do
    start_at = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
    end_at = DateTime.add(start_at, 1, :day)

    rows =
      Event
      |> where([event], event.tenant_id == ^tenant_id)
      |> where([event], event.occurred_at >= ^start_at and event.occurred_at < ^end_at)
      |> group_by([event], [
        event.tenant_id,
        event.event_type,
        event.source,
        event.status,
        event.provider,
        event.model
      ])
      |> select([event], %{
        tenant_id: event.tenant_id,
        date: type(^date, :date),
        event_type: event.event_type,
        source: event.source,
        status: event.status,
        provider: event.provider,
        model: event.model,
        event_count: count(event.id),
        message_count: coalesce(sum(event.message_count), 0),
        llm_attempt_count: coalesce(sum(event.llm_attempt_count), 0),
        retrieval_count: coalesce(sum(event.retrieval_count), 0),
        integration_event_count: coalesce(sum(event.integration_event_count), 0),
        input_tokens: coalesce(sum(event.input_tokens), 0),
        output_tokens: coalesce(sum(event.output_tokens), 0),
        estimated_cost_micros: coalesce(sum(event.estimated_cost_micros), 0),
        provider_actual_cost_micros: coalesce(sum(event.provider_actual_cost_micros), 0),
        error_count: filter(count(event.id), event.status == "failed"),
        rate_limited_count: filter(count(event.id), event.status == "rate_limited")
      })
      |> Repo.all()

    Repo.transaction(fn ->
      Enum.reduce(rows, 0, fn attrs, count ->
        attrs =
          attrs
          |> Map.put(:metadata, %{})
          |> stringify_keys()

        %DailyRollup{}
        |> DailyRollup.changeset(attrs)
        |> Repo.insert!(
          on_conflict:
            {:replace_all_except,
             [
               :id,
               :tenant_id,
               :date,
               :event_type,
               :source,
               :status,
               :provider,
               :model,
               :inserted_at
             ]},
          conflict_target: @rollup_conflict_target
        )

        count + 1
      end)
    end)
  end

  def prune_events_before(cutoff, opts \\ []) do
    query =
      Event
      |> where([event], event.occurred_at < ^cutoff)
      |> maybe_scope_tenant(opts)

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp filter_rollups(query, opts) do
    Enum.reduce(opts, query, fn
      {:date, %Date{} = date}, query ->
        where(query, [rollup], rollup.date == ^date)

      {:date_from, %Date{} = date}, query ->
        where(query, [rollup], rollup.date >= ^date)

      {:date_to, %Date{} = date}, query ->
        where(query, [rollup], rollup.date <= ^date)

      {_key, _value}, query ->
        query
    end)
  end

  defp maybe_filter_attempts(query, opts) do
    Enum.reduce(opts, query, fn
      {:provider, provider}, query when is_binary(provider) and provider != "" ->
        where(query, [attempt], attempt.provider == ^provider)

      {:model, model}, query when is_binary(model) and model != "" ->
        where(query, [attempt], attempt.model == ^model)

      {:date_from, %Date{} = date}, query ->
        start_at = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
        where(query, [attempt], attempt.inserted_at >= ^start_at)

      {:date_to, %Date{} = date}, query ->
        end_at = date |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
        where(query, [attempt], attempt.inserted_at < ^end_at)

      {_key, _value}, query ->
        query
    end)
  end

  defp pricing_assumptions(opts) do
    opts
    |> Keyword.get(:pricing, Pricing.default_pricing())
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
  end

  defp maybe_deactivate_route_scenarios(attrs, exclude_id \\ nil) do
    attrs = stringify_keys(attrs)

    if attrs["active"] in [true, "true"] do
      query =
        PricingScenario
        |> where([scenario], scenario.provider == ^attrs["provider"])
        |> where([scenario], scenario.model == ^attrs["model"])

      query =
        if is_integer(exclude_id) do
          where(query, [scenario], scenario.id != ^exclude_id)
        else
          query
        end

      Repo.update_all(query, set: [active: false])
    end
  end

  defp unwrap_transaction({:ok, result}), do: {:ok, result}
  defp unwrap_transaction({:error, changeset}), do: {:error, changeset}

  defp pricing_scenario_attrs(%PricingScenario{} = scenario) do
    %{
      "name" => scenario.name,
      "provider" => scenario.provider,
      "model" => scenario.model,
      "currency" => scenario.currency,
      "input_micros_per_million" => scenario.input_micros_per_million,
      "output_micros_per_million" => scenario.output_micros_per_million,
      "margin_benefit_percent" => scenario.margin_benefit_percent,
      "active" => scenario.active,
      "metadata" => scenario.metadata
    }
  end

  defp margin_target(opts) do
    case Keyword.get(opts, :margin_target, @default_margin_target) do
      margin when is_float(margin) and margin >= 0.0 and margin < 1.0 -> margin
      margin when is_integer(margin) and margin >= 0 and margin < 100 -> margin / 100
      _other -> @default_margin_target
    end
  end

  defp message_usage_row(attempts, pricing) do
    completed? =
      Enum.any?(attempts, &(&1.status == "succeeded" and final_answer_phase?(&1.workflow_phase)))

    visible_billable? =
      completed? or
        Enum.any?(
          attempts,
          &(&1.status in ["failed", "retrying"] and provider_runtime_failure?(&1))
        )

    input_tokens = Enum.sum(Enum.map(attempts, &(&1.input_tokens || 0)))
    output_tokens = Enum.sum(Enum.map(attempts, &(&1.output_tokens || 0)))
    local_estimated_cost = Enum.sum(Enum.map(attempts, &(&1.estimated_cost_micros || 0)))
    provider_actual_cost = Enum.sum(Enum.map(attempts, &(&1.provider_actual_cost_micros || 0)))
    scenario_cost = estimated_cost(input_tokens, output_tokens, pricing)

    selected_local_estimate =
      if(local_estimated_cost > 0, do: local_estimated_cost, else: scenario_cost)

    %{
      completed?: completed?,
      visible_billable?: visible_billable?,
      input_tokens: input_tokens,
      output_tokens: output_tokens,
      provider_requests: length(attempts),
      failed_provider_requests: Enum.count(attempts, &(&1.status in ["failed", "retrying"])),
      compaction_requests: Enum.count(attempts, &(&1.workflow_phase == "compaction")),
      estimated_cost_micros: selected_local_estimate,
      local_estimated_cost_micros: selected_local_estimate,
      provider_actual_cost_micros: provider_actual_cost,
      historical_cost_micros:
        if(provider_actual_cost > 0, do: provider_actual_cost, else: selected_local_estimate)
    }
  end

  defp provider_runtime_failure?(%{status: status}) when status in ["failed", "retrying"],
    do: true

  defp provider_runtime_failure?(_attempt), do: false

  defp final_answer_phase?(phase), do: phase in ["answer", "final_answer"]

  defp aggregate_usage([]) do
    %{
      mean_input_tokens: 0,
      mean_output_tokens: 0,
      mean_provider_requests: 0.0,
      p50_input_tokens: 0,
      p90_input_tokens: 0,
      p95_input_tokens: 0,
      p50_output_tokens: 0,
      p90_output_tokens: 0,
      p95_output_tokens: 0
    }
  end

  defp aggregate_usage(rows) do
    %{
      mean_input_tokens: rounded_mean(Enum.map(rows, & &1.input_tokens)),
      mean_output_tokens: rounded_mean(Enum.map(rows, & &1.output_tokens)),
      mean_provider_requests: rows |> Enum.map(& &1.provider_requests) |> rounded_float_mean(),
      p50_input_tokens: percentile(Enum.map(rows, & &1.input_tokens), 0.50),
      p90_input_tokens: percentile(Enum.map(rows, & &1.input_tokens), 0.90),
      p95_input_tokens: percentile(Enum.map(rows, & &1.input_tokens), 0.95),
      p50_output_tokens: percentile(Enum.map(rows, & &1.output_tokens), 0.50),
      p90_output_tokens: percentile(Enum.map(rows, & &1.output_tokens), 0.90),
      p95_output_tokens: percentile(Enum.map(rows, & &1.output_tokens), 0.95)
    }
  end

  defp average_cost_micros([], _pricing), do: 0

  defp average_cost_micros(rows, pricing) do
    total =
      rows
      |> Enum.map(fn row ->
        if row.estimated_cost_micros > 0 do
          row.estimated_cost_micros
        else
          estimated_cost(row.input_tokens, row.output_tokens, pricing)
        end
      end)
      |> Enum.sum()

    div(total, max(length(rows), 1))
  end

  defp average_provider_actual_cost_micros([]), do: 0

  defp average_provider_actual_cost_micros(rows) do
    total = Enum.sum(Enum.map(rows, &(&1.provider_actual_cost_micros || 0)))
    div(total, max(length(rows), 1))
  end

  defp average_historical_cost_micros([], _pricing), do: 0

  defp average_historical_cost_micros(rows, pricing) do
    total =
      rows
      |> Enum.map(fn row ->
        cond do
          row.provider_actual_cost_micros > 0 ->
            row.provider_actual_cost_micros

          row.estimated_cost_micros > 0 ->
            row.estimated_cost_micros

          true ->
            estimated_cost(row.input_tokens, row.output_tokens, pricing)
        end
      end)
      |> Enum.sum()

    div(total, max(length(rows), 1))
  end

  defp estimated_cost(input_tokens, output_tokens, pricing) do
    input = div((input_tokens || 0) * integer(pricing["input_micros_per_million"]), 1_000_000)
    output = div((output_tokens || 0) * integer(pricing["output_micros_per_million"]), 1_000_000)
    input + output
  end

  defp cost_samples(cost_per_message_micros) do
    %{
      "100" => cost_per_message_micros * 100,
      "1000" => cost_per_message_micros * 1_000,
      "10000" => cost_per_message_micros * 10_000
    }
  end

  defp tier_rows(cost_per_message_micros, margin_target) do
    Map.new(@tier_prices, fn {tier, revenue_micros} ->
      allowance =
        if cost_per_message_micros > 0 do
          max_spend = trunc(revenue_micros * (1.0 - margin_target))
          div(max_spend, cost_per_message_micros)
        else
          nil
        end

      {tier,
       %{
         monthly_price_micros: revenue_micros,
         customer_label: if(tier == "Pro", do: "unlimited", else: "metered"),
         suggested_visible_message_allowance: allowance,
         internal_fair_use_required?: tier == "Pro"
       }}
    end)
  end

  defp rounded_mean(values) do
    values = Enum.filter(values, &is_integer/1)
    if values == [], do: 0, else: round(Enum.sum(values) / length(values))
  end

  defp rounded_float_mean(values) do
    values = Enum.filter(values, &is_integer/1)
    if values == [], do: 0.0, else: Float.round(Enum.sum(values) / length(values), 2)
  end

  defp percentile([], _p), do: 0

  defp percentile(values, p) do
    values = Enum.sort(Enum.filter(values, &is_integer/1))
    index = min(max(ceil(length(values) * p) - 1, 0), length(values) - 1)
    Enum.at(values, index, 0)
  end

  defp integer(value) when is_integer(value), do: value
  defp integer(value) when is_float(value), do: trunc(value)
  defp integer(_value), do: 0

  defp maybe_scope_tenant(query, opts) do
    case Keyword.get(opts, :tenant_id) do
      id when is_integer(id) -> where(query, [event], event.tenant_id == ^id)
      _other -> query
    end
  end

  defp stringify_keys(map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_defaults(attrs) do
    attrs
    |> Map.put_new("status", "succeeded")
    |> Map.put_new("provider", "none")
    |> Map.put_new("model", "none")
    |> Map.put("metadata", Event.safe_metadata(attrs["metadata"] || %{}))
  end

  defp upsert_event(%Scope{} = scope, attrs) when is_map(attrs) or is_list(attrs) do
    attrs =
      attrs
      |> Map.new()
      |> stringify_keys()
      |> Map.put("tenant_id", scope.tenant_id)
      |> Map.put_new("occurred_at", utc_now())
      |> normalize_defaults()

    %Event{}
    |> Event.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, event} ->
        emit_usage_telemetry(event)
        {:ok, event}

      {:error, changeset} = error ->
        if idempotency_conflict?(changeset) do
          update_conflicting_event(scope, attrs)
        else
          error
        end
    end
  end

  defp update_conflicting_event(%Scope{} = scope, attrs) do
    case Repo.get_by(Event, tenant_id: scope.tenant_id, idempotency_key: attrs["idempotency_key"]) do
      %Event{} = event ->
        event
        |> Event.changeset(attrs)
        |> Repo.update()

      nil ->
        {:error, :idempotency_conflict_not_found}
    end
  end

  defp llm_attempt_usage_metadata(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}

    %{}
    |> maybe_put_metadata("usage_source", metadata["usage_source"] || usage_source(attempt))
    |> maybe_put_metadata("provider_actual_cost_unit", metadata["provider_actual_cost_unit"])
    |> maybe_put_metadata(
      "generation_reconciliation_status",
      metadata["generation_reconciliation_status"]
    )
  end

  defp usage_source(%Attempt{provider_actual_cost_micros: cost})
       when is_integer(cost) and cost > 0,
       do: "provider_actual"

  defp usage_source(%Attempt{input_tokens: input, output_tokens: output})
       when is_integer(input) or is_integer(output),
       do: "local_estimate"

  defp usage_source(%Attempt{}), do: "missing_provider_usage"

  defp maybe_put_metadata(metadata, _key, nil), do: metadata
  defp maybe_put_metadata(metadata, _key, ""), do: metadata
  defp maybe_put_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp attempt_status(%Attempt{error_type: "rate_limited"}), do: "rate_limited"
  defp attempt_status(%Attempt{status: "succeeded"}), do: "succeeded"
  defp attempt_status(%Attempt{status: "failed"}), do: "failed"
  defp attempt_status(%Attempt{status: "retrying"}), do: "failed"
  defp attempt_status(%Attempt{}), do: "skipped"

  defp usage_status(status) when status in ["processed", "accepted", "duplicate"], do: "succeeded"
  defp usage_status("failed"), do: "failed"
  defp usage_status("ignored"), do: "skipped"
  defp usage_status(_status), do: "succeeded"

  defp idempotency_conflict?(changeset) do
    Enum.any?(changeset.errors, fn
      {_field, {_message, opts}} ->
        opts[:constraint] == :unique and
          opts[:constraint_name] == "usage_events_tenant_idempotency_key_index"

      _other ->
        false
    end)
  end

  defp emit_usage_telemetry(%Event{} = event) do
    AgenticAssistantPlatformVe.Telemetry.execute(
      [:agentic_assistant_platform_ve, :usage, :event],
      %{count: 1},
      %{
        tenant_id: event.tenant_id,
        event_type: event.event_type,
        source: event.source,
        status: event.status,
        provider: event.provider,
        model: event.model
      }
    )
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
