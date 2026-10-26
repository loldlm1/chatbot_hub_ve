defmodule AgenticAssistantPlatformVe.Assistant.LiveHTTP do
  @moduledoc "Loopback-only opt-in QA client; no secret URLs or response bodies in diagnostics."
  def request(ctx, method, path, body \\ nil, capability \\ nil, extra_headers \\ []) do
    headers =
      [{"authorization", "Bearer " <> ctx.widget_token}, {"origin", ctx.origin}] ++ extra_headers

    headers =
      if capability, do: [{"x-conversation-capability", capability} | headers], else: headers

    opts = [
      url: ctx.base_url <> path,
      method: method,
      headers: headers,
      retry: false,
      redirect: false,
      receive_timeout: 35_000,
      decode_body: false
    ]

    opts = if is_nil(body), do: opts, else: Keyword.put(opts, :json, body)

    case Req.request(opts) do
      {:ok, response} -> {:ok, response.status, response.body}
      _ -> {:error, :qa_http_unavailable}
    end
  rescue
    _ -> {:error, :qa_http_unavailable}
  end

  def json(ctx, method, path, body, capability, expected) do
    with {:ok, ^expected, raw} <- request(ctx, method, path, body, capability),
         {:ok, value} when is_map(value) <- Jason.decode(raw),
         do: {:ok, value},
         else: (_ -> {:error, :qa_http_contract_failed})
  end

  def create(ctx) do
    with {:ok, %{"conversation" => %{"id" => id}, "capability" => cap}} <-
           json(ctx, :post, "/api/v2/chat/conversations", %{}, nil, 201),
         do: {:ok, %{id: id, capability: cap}}
  end

  def submit(ctx, conversation, input) do
    json(
      ctx,
      :post,
      path(conversation) <> "/turns",
      %{input: input, client_turn_id: "qa_" <> Ecto.UUID.generate()},
      conversation.capability,
      202
    )
  end

  def events(ctx, conversation, turn, deadline, cursor \\ 0, collected \\ []) do
    if System.monotonic_time(:millisecond) >= deadline do
      {:error, :qa_stream_deadline}
    else
      query = if cursor == 0, do: "", else: "?cursor=#{cursor}"

      with {:ok, 200, raw} <-
             request(ctx, :get, turn["events"] <> query, nil, conversation.capability, [
               {"accept", "text/event-stream"}
             ]),
           true <- is_binary(raw) and byte_size(raw) <= 1_048_576,
           {:ok, page} <- frames(raw) do
        all = Enum.uniq_by(collected ++ page, & &1["id"])

        if Enum.any?(all, &(&1["type"] in ["turn.completed", "turn.failed", "turn.cancelled"])) do
          {:ok, all}
        else
          next = Enum.reduce(all, cursor, &max(&1["id"], &2))
          events(ctx, conversation, turn, deadline, next, all)
        end
      else
        _ -> {:error, :qa_stream_contract_failed}
      end
    end
  end

  def path(conversation), do: "/api/v2/chat/conversations/" <> conversation.id

  defp frames(raw) do
    frames = String.split(raw, "\n\n", trim: true)

    Enum.reduce_while(frames, {:ok, []}, fn frame, {:ok, rows} ->
      case Enum.find(String.split(frame, "\n"), &String.starts_with?(&1, "data: ")) do
        nil ->
          {:cont, {:ok, rows}}

        "data: " <> json ->
          case Jason.decode(json) do
            {:ok, %{"id" => id, "type" => type} = event}
            when is_integer(id) and is_binary(type) ->
              {:cont, {:ok, rows ++ [event]}}

            _ ->
              {:halt, {:error, :qa_stream_contract_failed}}
          end
      end
    end)
  end
end
