defmodule AgenticAssistantPlatformVeWeb.ChatStream do
  @moduledoc "Shared bounded replay/subscriber lifecycle; authorization belongs to each adapter."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.EventStore
  alias AgenticAssistantPlatformVe.Providers.Admission
  alias AgenticAssistantPlatformVeWeb.StreamLease
  @pubsub AgenticAssistantPlatformVe.PubSub
  @admission AgenticAssistantPlatformVe.Chat.StreamAdmission

  def serve(conn, scope, session_id, turn, cursor, attempt, authorize, on_error) do
    case Admission.acquire(scope, name: @admission) do
      {:ok, permit} ->
        try do
          deadline = System.monotonic_time(:millisecond) + 29_000
          {:ok, lease} = StreamLease.start(self())

          try do
            :ok = Phoenix.PubSub.subscribe(@pubsub, EventStore.topic(turn))
            # Subscribe before committed catch-up. Authorization runs before every
            # page, including the initial one; detachment never cancels inference.
            with :ok <- authorize.(),
                 {:ok, page} <-
                   Chat.events_after(scope, session_id, turn.public_id, cursor, attempt: attempt) do
              conn =
                conn
                |> put_resp_content_type("text/event-stream")
                |> put_resp_header("cache-control", "no-store")
                |> put_resp_header("x-accel-buffering", "no")
                |> send_chunked(200)

              stream(conn, scope, session_id, turn.public_id, page, deadline, authorize)
            else
              {:error, reason} -> on_error.(conn, reason)
            end
          after
            StreamLease.stop(lease)
          end
        after
          try do
            Phoenix.PubSub.unsubscribe(@pubsub, EventStore.topic(turn))
          rescue
            _ -> :ok
          catch
            _, _ -> :ok
          after
            Admission.release(permit, name: @admission)
          end
        end

      {:error, reason} ->
        on_error.(conn, reason)
    end
  end

  defp stream(conn, scope, id, turn_id, page, deadline, authorize) do
    case send_events(conn, page.events, deadline) do
      {:error, _} ->
        conn

      {:ok, conn} ->
        cond do
          page.terminal and not page.has_more ->
            conn

          System.monotonic_time(:millisecond) >= deadline ->
            conn

          true ->
            remaining = max(deadline - System.monotonic_time(:millisecond), 0)
            if not page.has_more, do: wait(min(remaining, 500))

            with true <- System.monotonic_time(:millisecond) < deadline,
                 :ok <- authorize.(),
                 {:ok, next} <-
                   Chat.events_after(scope, id, turn_id, page.cursor, attempt: page.attempt),
                 true <- System.monotonic_time(:millisecond) < deadline,
                 {:ok, conn} <- heartbeat(conn, next.events) do
              stream(conn, scope, id, turn_id, next, deadline, authorize)
            else
              _ -> conn
            end
        end
    end
  end

  defp send_events(conn, events, deadline) do
    Enum.reduce_while(events, {:ok, conn}, fn event, {:ok, current} ->
      data = [
        "id: ",
        Integer.to_string(event.id),
        "\nevent: ",
        event.type,
        "\ndata: ",
        Jason.encode!(event),
        "\n\n"
      ]

      result =
        if System.monotonic_time(:millisecond) < deadline,
          do: chunk(current, data),
          else: {:error, :deadline_exceeded}

      case result do
        {:ok, sent} -> {:cont, {:ok, sent}}
        error -> {:halt, error}
      end
    end)
  end

  defp heartbeat(conn, []), do: chunk(conn, ": heartbeat\n\n")
  defp heartbeat(conn, _), do: {:ok, conn}

  defp wait(timeout) do
    receive do
      {:chat_events, _, _} -> drain(100)
    after
      timeout -> :ok
    end
  end

  defp drain(0), do: :ok

  defp drain(left) do
    receive do
      {:chat_events, _, _} -> drain(left - 1)
    after
      0 -> :ok
    end
  end

  def cursor(conn, params) do
    header = get_req_header(conn, "last-event-id")

    value =
      case {header, params["cursor"]} do
        {[], nil} -> 0
        {[], value} -> value
        {[value], nil} -> value
        _ -> :invalid
      end

    attempt =
      case params["attempt"] do
        nil ->
          nil

        value when is_binary(value) and byte_size(value) <= 4 ->
          case Integer.parse(value) do
            {n, ""} when n in 1..1001 -> n
            _ -> :invalid
          end

        _ ->
          :invalid
      end

    if attempt == :invalid or value == :invalid,
      do: {:error, :invalid_cursor},
      else: {:ok, value, attempt}
  end
end
