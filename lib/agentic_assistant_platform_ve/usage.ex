defmodule AgenticAssistantPlatformVe.Usage do
  @moduledoc "Tenant-scoped domain event counts and retained aggregates. Model accounting lives in Assistant.Audit."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Integrations.Event, as: IntegrationEvent
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage.{DailyRollup, Event}
  @rollup_conflict_target [:tenant_id, :date, :event_type, :source, :status, :provider, :model]

  def record_event(%Scope{} = scope, attrs) when is_map(attrs) or is_list(attrs) do
    with {:ok, _tenant} <- Tenants.ensure_active_scope(scope) do
      attrs =
        attrs
        |> Map.new()
        |> stringify_keys()
        |> Map.put("tenant_id", scope.tenant_id)
        |> Map.put_new("occurred_at", utc_now())
        |> normalize_defaults()

      %Event{}
      |> Event.changeset(attrs)
      |> Repo.insert(
        on_conflict: :nothing,
        conflict_target:
          {:unsafe_fragment, "(tenant_id, idempotency_key) WHERE idempotency_key IS NOT NULL"},
        log: false,
        telemetry_event: nil
      )
      |> case do
        {:ok, %Event{id: nil}} ->
          case Repo.get_by(
                 Event,
                 [tenant_id: scope.tenant_id, idempotency_key: attrs["idempotency_key"]],
                 log: false,
                 telemetry_event: nil
               ) do
            %Event{} = existing -> {:ok, existing}
            nil -> {:error, :idempotency_conflict_not_found}
          end

        {:ok, event} ->
          emit_usage_telemetry(event)
          {:ok, event}

        error ->
          error
      end
    end
  end

  def record_message(%Scope{} = scope, %Message{} = message)
      when scope.tenant_id == message.tenant_id do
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

  def record_message(%Scope{}, %Message{}), do: {:error, :forbidden}

  def record_retrieval(%Scope{} = scope, %RetrievalTrace{} = trace)
      when scope.tenant_id == trace.tenant_id do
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

  def record_retrieval(%Scope{}, %RetrievalTrace{}), do: {:error, :forbidden}

  def record_integration_event(%Scope{} = scope, %IntegrationEvent{} = event)
      when scope.tenant_id == event.tenant_id do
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

  def record_integration_event(%Scope{}, %IntegrationEvent{}), do: {:error, :forbidden}

  def list_daily_rollups(%Scope{} = scope, opts \\ []) do
    DailyRollup
    |> where([rollup], rollup.tenant_id == ^scope.tenant_id)
    |> filter_rollups(opts)
    |> order_by([rollup], desc: rollup.date, asc: rollup.source, asc: rollup.event_type)
    |> limit(^Keyword.get(opts, :limit, 30))
    |> Repo.all()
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
    if Keyword.has_key?(opts, :tenant_id) and
         not (is_integer(opts[:tenant_id]) and opts[:tenant_id] > 0) do
      {:error, :invalid_scope}
    else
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
