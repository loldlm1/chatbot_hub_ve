defmodule AgenticAssistantPlatformVeWeb.Api.V2.Chat.EventController do
  use AgenticAssistantPlatformVeWeb, :controller
  alias AgenticAssistantPlatformVe.{ApiKeys, Chat}
  alias AgenticAssistantPlatformVe.Chat.{EventStore, Turn}
  alias AgenticAssistantPlatformVe.Providers.Admission
  alias AgenticAssistantPlatformVeWeb.Api.V2.Chat.{ErrorHelpers, Projection}
  alias AgenticAssistantPlatformVeWeb.Plugs.ChatAuth
  alias AgenticAssistantPlatformVeWeb.StreamLease
  @pubsub AgenticAssistantPlatformVe.PubSub
  @admission AgenticAssistantPlatformVe.Chat.StreamAdmission

  def index(conn, %{"id" => id, "turn_id" => turn_id} = params) do
    with true <- Map.keys(params) -- ["id", "turn_id", "cursor", "attempt"] == [],
         :ok <- Projection.rate(conn, :events, 30),
         {:ok, session} <- Projection.authorize(conn, id),
         %Turn{chat_session_id: session_id} = turn when session_id == session.id <-
           Chat.get_turn(conn.assigns.tenant_scope, turn_id),
         {:ok, cursor, attempt} <- cursor(conn, params),
         {:ok, permit} <- Admission.acquire(conn.assigns.tenant_scope, name: @admission) do
      try do
        # Graceful EOF precedes the independent hard lease, including initial catch-up time.
        deadline = System.monotonic_time(:millisecond) + 29_000
        {:ok, lease} = StreamLease.start(self())

        try do
          :ok = Phoenix.PubSub.subscribe(@pubsub, EventStore.topic(turn))
          # Subscribe FIRST; committed-row catch-up plus polling covers both the
          # subscription race and a process dying between commit and notification.
          case Chat.events_after(conn.assigns.tenant_scope, id, turn_id, cursor, attempt: attempt) do
            {:ok, page} ->
              conn =
                conn
                |> put_resp_content_type("text/event-stream")
                |> put_resp_header("cache-control", "no-store")
                |> put_resp_header("x-accel-buffering", "no")
                |> send_chunked(200)

              stream(conn, id, turn_id, page, deadline)

            {:error, reason} ->
              ErrorHelpers.send_error(conn, reason)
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
    else
      false -> ErrorHelpers.send_error(conn, :invalid_request)
      nil -> ErrorHelpers.send_error(conn, :not_found)
      %Turn{} -> ErrorHelpers.send_error(conn, :not_found)
      {:error, reason} -> ErrorHelpers.send_error(conn, reason)
    end
  end

  defp stream(conn, id, turn_id, page, deadline) do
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
                 :ok <- still_authorized(conn, id),
                 {:ok, next} <-
                   Chat.events_after(conn.assigns.tenant_scope, id, turn_id, page.cursor,
                     attempt: page.attempt
                   ),
                 true <- System.monotonic_time(:millisecond) < deadline,
                 {:ok, conn} <- heartbeat(conn, next.events) do
              stream(conn, id, turn_id, next, deadline)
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

  defp still_authorized(conn, id) do
    with {:ok, token} <- ChatAuth.token(conn),
         {:ok, %{scope: scope}} <- ApiKeys.verify_token(token, "widget", ["widget:chat"]),
         true <- scope.tenant_id == conn.assigns.tenant_scope.tenant_id,
         {:ok, _} <- Projection.authorize(conn, id),
         do: :ok,
         else: (_ -> {:error, :forbidden})
  end

  defp cursor(conn, params) do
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
