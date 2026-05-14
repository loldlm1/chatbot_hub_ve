defmodule ChatbotHubVe.Usage do
  import Ecto.Query

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Integrations.Event, as: IntegrationEvent
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Usage.DailyRollup
  alias ChatbotHubVe.Usage.Event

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

  def record_llm_attempt(%Scope{} = scope, %Attempt{} = attempt) do
    record_event(scope, %{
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
      estimated_cost_micros: attempt.estimated_cost_micros || 0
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
    ChatbotHubVe.Telemetry.execute(
      [:chatbot_hub_ve, :usage, :event],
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
