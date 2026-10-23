defmodule AgenticAssistantPlatformVe.Usage do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Integrations.Event, as: IntegrationEvent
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

  @doc "Records one actual native send; financial truth remains the reservation ledger."
  def record_agent_dispatch(
        %AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch{} = dispatch
      ) do
    alias AgenticAssistantPlatformVe.AgentRuntime.{Run, Scope, Inference.Dispatches}

    case Repo.get(Run, dispatch.run_id, log: false) do
      %Run{tenant_id: tenant_id, organization_id: nil} = run when is_integer(tenant_id) ->
        with {:ok, row} <- Dispatches.get(Scope.of(run), dispatch.id) do
          scope = Tenants.get_tenant!(tenant_id) |> Tenants.scope_for_tenant()

          upsert_agent_event(scope, %{
            event_type: "agent.dispatch",
            source: "agent_runtime",
            status: native_dispatch_status(row),
            occurred_at: DateTime.truncate(row.sent_at || dispatch.inserted_at, :second),
            idempotency_key: "agent_dispatch:#{row.id}",
            reference_type: "agent_dispatch",
            reference_public_id: row.id,
            provider: row.provider,
            model: row.model,
            llm_attempt_count: 1,
            input_tokens: row.input_tokens || 0,
            output_tokens: row.output_tokens || 0,
            provider_actual_cost_micros: row.provider_actual_cost_micros || 0,
            metadata: %{
              "usage_source" => row.usage_source,
              "input_usage_known" => not is_nil(row.input_tokens),
              "output_usage_known" => not is_nil(row.output_tokens),
              "cost_known" => not is_nil(row.provider_actual_cost_micros),
              "background" => row.background,
              "purpose" => row.purpose,
              "accounting_status" => row.accounting_status
            }
          })
        else
          _ -> {:ok, :skipped}
        end

      _ ->
        {:ok, :skipped}
    end
  end

  defp upsert_agent_event(scope, attrs) do
    attrs =
      attrs
      |> Map.put(:tenant_id, scope.tenant_id)
      |> Map.update!(:metadata, &Map.put(&1, "source", "native_dispatch"))

    %Event{}
    |> Event.changeset(attrs)
    |> Repo.insert(
      on_conflict:
        {:replace,
         [
           :status,
           :input_tokens,
           :output_tokens,
           :provider_actual_cost_micros,
           :metadata,
           :updated_at
         ]},
      conflict_target:
        {:unsafe_fragment, "(tenant_id, idempotency_key) WHERE idempotency_key IS NOT NULL"},
      returning: true,
      log: false
    )
  end

  defp native_dispatch_status(%{outcome: "completed"}), do: "succeeded"
  defp native_dispatch_status(%{outcome: "quota"}), do: "rate_limited"
  defp native_dispatch_status(%{outcome: nil}), do: "skipped"
  defp native_dispatch_status(_), do: "failed"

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

  def message_economics(%Scope{} = scope, opts \\ []),
    do: __MODULE__.NativeEconomics.load({:tenant, scope.tenant_id}, opts)

  def global_message_economics(opts \\ []), do: __MODULE__.NativeEconomics.load(:global, opts)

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

    Repo.transaction(fn ->
      lock_key = "usage-rollup:#{tenant_id}:#{Date.to_iso8601(date)}"

      Ecto.Adapters.SQL.query!(
        Repo,
        "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))",
        [lock_key],
        log: false
      )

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
          provider_actual_cost_micros:
            fragment("COALESCE(SUM(?), 0)::bigint", event.provider_actual_cost_micros),
          error_count: filter(count(event.id), event.status == "failed"),
          rate_limited_count: filter(count(event.id), event.status == "rate_limited")
        })
        |> Repo.all()

      from(rollup in DailyRollup, where: rollup.tenant_id == ^tenant_id and rollup.date == ^date)
      |> Repo.delete_all(log: false)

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
