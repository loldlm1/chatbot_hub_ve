defmodule AgenticAssistantPlatformVe.Chat.EventStore do
  @moduledoc "Atomic event acceptance, attempt-fenced replay and content-free wakeups."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.Chat.{
    Redactor,
    SessionStore,
    Turn,
    TurnEvent,
    TurnLifecycle,
    TurnStore
  }

  @private [log: false, telemetry_event: nil, timeout: 3_000]
  @terminal ~w(turn.completed turn.failed turn.cancelled)
  @types ~w(turn.started text.delta tool.started tool.completed turn.completed turn.failed turn.cancelled)
  @tools ~w(search_products read_product_facts)
  @citation_fields ~w(reference title url image_url external_id sku facts_source currency price price_ves price_usd reference_currency reference_price exchange_rate exchange_rate_updated_at price_updated_at in_stock available purchasable available_quantity updated_at)

  def append(scope, %Turn{} = attempt, event) do
    with {:ok, type, payload} <- project(event),
         {:ok, turn} <-
           SessionStore.with_locked(scope, attempt.chat_session_id, fn session ->
             turn = TurnStore.locked!(scope, session, attempt.id)
             TurnLifecycle.require_current!(attempt, session, turn)
             insert!(scope, session, turn, type, payload)
           end) do
      notify(turn)
      :ok
    end
  end

  @doc "Called only inside the tenant/session/turn transaction; returns updated counters."
  def insert!(scope, session, turn, type, payload) when type in @types do
    terminal = type in @terminal
    bytes = byte_size(Jason.encode!(payload)) + map_size(payload) * 4 + 128
    text_bytes = if type == "text.delta", do: byte_size(payload["text"]), else: 0
    reserved = if terminal, do: 0, else: 24_576
    count_limit = if terminal, do: 8192, else: 8191

    if bytes > 24_576 or turn.event_count + 1 > count_limit or
         turn.event_bytes + bytes > 1_048_576 - reserved or
         turn.event_text_bytes + text_bytes > 8_000,
       do: Repo.rollback(:output_limit)

    now = SessionStore.utc_now()
    expiry = Enum.min_by([session.expires_at, DateTime.add(now, 7, :day)], &DateTime.to_unix/1)

    attrs = %{
      tenant_id: scope.tenant_id,
      chat_session_id: session.id,
      chat_turn_id: turn.id,
      attempt: turn.retry_count + 1,
      generation: turn.attempt_generation,
      type: type,
      terminal: terminal,
      payload: payload,
      retention_until: expiry
    }

    case Repo.insert(TurnEvent.changeset(attrs), @private) do
      {:ok, _} -> :ok
      {:error, _} -> Repo.rollback(:event_unavailable)
    end

    turn
    |> Ecto.Changeset.change(
      event_count: turn.event_count + 1,
      event_bytes: turn.event_bytes + bytes,
      event_text_bytes: turn.event_text_bytes + text_bytes
    )
    |> Repo.update!(@private)
  end

  def completed_payload(session, result) do
    citations = result |> Map.get(:citations, []) |> Enum.take(5) |> Enum.map(&citation/1)
    %{"conversation_version" => session.conversation_version + 1, "citations" => citations}
  end

  def events_after(scope, session_id, turn_id, cursor, opts \\ []) do
    with {:ok, cursor} <- cursor(cursor) do
      SessionStore.with_locked(scope, session_id, fn session ->
        turn = TurnStore.locked!(scope, session, turn_id)
        attempt = turn.retry_count + 1
        if opts[:attempt] not in [nil, attempt], do: Repo.rollback(:attempt_changed)
        now = SessionStore.utc_now()

        owned =
          from e in TurnEvent,
            where:
              e.tenant_id == ^scope.tenant_id and
                e.chat_session_id == ^session.id and e.chat_turn_id == ^turn.id

        current = from e in owned, where: e.attempt == ^attempt and e.retention_until > ^now
        validate_cursor!(owned, current, turn, cursor, attempt, now)
        limit = opts[:limit]
        limit = if is_integer(limit) and limit in 1..100, do: limit, else: 100

        rows =
          Repo.all(
            from(e in current, where: e.id > ^cursor, order_by: e.id, limit: ^(limit + 1)),
            @private
          )

        events = rows |> Enum.take(limit) |> Enum.map(&dto(&1, turn.public_id))

        %{
          events: events,
          cursor: if(events == [], do: cursor, else: List.last(events).id),
          attempt: attempt,
          generation: turn.attempt_generation,
          status: turn.status,
          terminal: turn.status in ~w(completed failed cancelled),
          has_more: length(rows) > limit
        }
      end)
    end
  end

  def topic(%Turn{} = turn), do: "chat-events:#{turn.tenant_id}:#{turn.id}"

  def notify(%Turn{} = turn) do
    # Outer transactions may still roll back. Missed wakeups are harmless: SSE
    # polls committed rows, and never treats a notification as event data.
    if not Repo.in_transaction?(),
      do:
        Phoenix.PubSub.broadcast(
          AgenticAssistantPlatformVe.PubSub,
          topic(turn),
          {:chat_events, turn.public_id, turn.retry_count + 1}
        )

    :ok
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
    :throw, _ -> :ok
  end

  def notify_result({:ok, %Turn{} = turn} = result) do
    notify(turn)
    result
  end

  def notify_result(result), do: result

  defp project(%{type: :delta, text: text} = event)
       when map_size(event) == 2 and is_binary(text) and byte_size(text) in 1..8_000 do
    if String.valid?(text) do
      {text, _} = Redactor.redact(text)
      {:ok, "text.delta", %{"text" => text}}
    else
      {:error, :event_unavailable}
    end
  end

  defp project(%{type: :tool_status, name: name, phase: phase} = event)
       when map_size(event) == 3 and name in @tools and phase in [:started, :completed, :failed] do
    type = if phase == :started, do: "tool.started", else: "tool.completed"
    {:ok, type, %{"name" => name, "status" => Atom.to_string(phase)}}
  end

  defp project(_), do: {:error, :event_unavailable}

  defp citation(value) when is_map(value) do
    value
    |> Map.take(@citation_fields)
    |> Map.new(fn {key, value} ->
      limit = if key in ["url", "image_url"], do: 1024, else: 256

      safe =
        cond do
          is_binary(value) and String.valid?(value) and byte_size(value) <= limit -> value
          is_nil(value) or is_boolean(value) or is_integer(value) -> value
          true -> nil
        end

      {key, safe}
    end)
  end

  defp citation(_), do: %{}

  defp cursor(value) when is_integer(value) and value in 0..9_223_372_036_854_775_807,
    do: {:ok, value}

  defp cursor(value) when is_binary(value) and byte_size(value) in 1..19 do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> cursor(number)
      _ -> {:error, :invalid_cursor}
    end
  end

  defp cursor(_), do: {:error, :invalid_cursor}

  defp validate_cursor!(owned, current, turn, cursor, attempt, now) do
    if turn.event_count > 0 and not Repo.exists?(current, @private),
      do: Repo.rollback(:expired_event_history)

    if cursor > 0 do
      case Repo.one(from(e in owned, where: e.id == ^cursor), @private) do
        %TurnEvent{attempt: other} when other != attempt ->
          Repo.rollback(:attempt_changed)

        %TurnEvent{retention_until: expiry} ->
          if DateTime.compare(expiry, now) != :gt, do: Repo.rollback(:expired_event_history)

        nil ->
          Repo.rollback(:invalid_cursor)
      end
    end
  end

  defp dto(event, public_id),
    do: %{
      id: event.id,
      type: event.type,
      turn_id: public_id,
      attempt: event.attempt,
      generation: event.generation,
      payload: event.payload
    }
end
