defmodule AgenticAssistantPlatformVe.AgentMemory.EventBuilder do
  @moduledoc """
  Builds safe AgentMemory event attributes from completed chat turns.

  The builder consumes persisted, already-redacted chat rows and sanitized
  assistant metadata. It does not accept raw prompts, provider envelopes, raw
  responses, credentials, or authorization headers.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn

  @assistant_peer_key "assistant:default"
  @retention_policy "rolling_30d"
  @unsafe_keys ~w(
    access_token
    api-key
    api_key
    authorization
    bearer
    cookie
    credential
    credentials
    headers
    messages
    password
    provider_prompt
    provider_request
    provider_response
    raw_body
    raw_prompt
    raw_request
    raw_response
    refresh_token
    request_body
    response_body
    secret
    set-cookie
    token
  )

  @grounding_fields ~w(
    retrieval_mode
    live_facts_status
    trace_public_id
  )

  @public_card_fields ~w(
    citation_key
    currency
    exchange_rate
    exchange_rate_updated_at
    external_id
    facts_source
    in_stock
    price
    price_updated_at
    purchasable
    reference_currency
    reference_price
    sku
    title
    url
  )

  def shopper_peer_attrs(%Turn{session: %Session{} = session}) do
    %{
      peer_key: shopper_peer_key(session),
      peer_type: "shopper",
      display_label: "Shopper",
      metadata: %{"source" => "chat_session"}
    }
  end

  def assistant_peer_attrs(%Turn{}) do
    %{
      peer_key: @assistant_peer_key,
      peer_type: "assistant",
      display_label: "Assistant",
      metadata: %{"source" => "tenant_default"}
    }
  end

  def build_turn_events(turn, opts \\ [])

  def build_turn_events(%Turn{} = turn, opts) do
    with :ok <- ensure_completed_turn(turn),
         :ok <- ensure_safe_inputs(turn, opts) do
      user_peer_id = opts |> Keyword.get(:shopper_peer) |> peer_id()
      assistant_peer_id = opts |> Keyword.get(:assistant_peer) |> peer_id()

      events =
        [
          user_message_event(turn, user_peer_id),
          assistant_message_event(turn, assistant_peer_id)
        ] ++ negative_finding_events(turn, assistant_peer_id, opts)

      {:ok, events}
    end
  end

  def build_turn_events(_turn, _opts), do: {:error, :invalid_turn}

  defp ensure_completed_turn(%Turn{
         status: "completed",
         session: %Session{},
         user_message: %Message{} = user,
         assistant_message: %Message{} = assistant
       }) do
    if Enum.all?(
         [user, assistant],
         &(DateTime.compare(&1.retention_until, DateTime.utc_now(:second)) == :gt and
             &1.content_redacted != "")
       ), do: :ok, else: {:error, :turn_not_completed}
  end

  defp ensure_completed_turn(%Turn{status: status}) when status in ["failed", "cancelled"],
    do: {:error, :turn_not_completed}

  defp ensure_completed_turn(%Turn{}), do: {:error, :turn_not_completed}

  defp ensure_safe_inputs(%Turn{} = turn, opts) do
    with :ok <- reject_unsafe_map(turn.metadata, "turn.metadata"),
         :ok <- reject_unsafe_map(turn.user_message.metadata, "user_message.metadata"),
         :ok <- reject_unsafe_map(turn.assistant_message.metadata, "assistant_message.metadata"),
         :ok <- reject_unsafe_map(Keyword.get(opts, :negative_findings, []), "negative_findings") do
      :ok
    end
  end

  defp user_message_event(%Turn{user_message: user_message} = turn, peer_id) do
    %{
      agent_memory_peer_id: peer_id,
      source_message_id: user_message.id,
      event_key: "chat_turn:#{turn.id}:user_message:#{user_message.id}",
      event_type: "user_message",
      role: "user",
      content_redacted: user_message.content_redacted,
      content_hash: user_message.content_hash,
      source_start_sequence: user_message.sequence,
      source_end_sequence: user_message.sequence,
      source_message_ids: [user_message.id],
      payload: %{
        "source" => "chat_message",
        "message" => message_payload(user_message),
        "turn" => turn_payload(turn)
      },
      privacy_class: "redacted_message",
      retention_policy: @retention_policy,
      expires_at: event_expires_at([user_message])
    }
  end

  defp assistant_message_event(%Turn{assistant_message: assistant_message} = turn, peer_id) do
    %{
      agent_memory_peer_id: peer_id,
      source_message_id: assistant_message.id,
      event_key: "chat_turn:#{turn.id}:assistant_message:#{assistant_message.id}",
      event_type: "assistant_message",
      role: "assistant",
      content_redacted: assistant_message.content_redacted,
      content_hash: assistant_message.content_hash,
      source_start_sequence: assistant_message.sequence,
      source_end_sequence: assistant_message.sequence,
      source_message_ids: [assistant_message.id],
      payload: %{
        "source" => "chat_message",
        "message" => message_payload(assistant_message),
        "assistant" => assistant_payload(assistant_message),
        "turn" => turn_payload(turn)
      },
      privacy_class: "redacted_message",
      retention_policy: @retention_policy,
      expires_at: event_expires_at([assistant_message])
    }
  end

  defp negative_finding_events(%Turn{} = turn, peer_id, opts) do
    turn
    |> negative_findings(opts)
    |> Enum.map(fn finding ->
      safe_finding = safe_negative_finding(finding)

      %{
        agent_memory_peer_id: peer_id,
        event_key: "chat_turn:#{turn.id}:negative_finding:#{finding_key(safe_finding)}",
        event_type: "negative_finding",
        role: "assistant",
        content_redacted: negative_finding_text(safe_finding),
        source_start_sequence: turn.user_message.sequence,
        source_end_sequence: turn.assistant_message.sequence,
        source_message_ids: [turn.user_message.id, turn.assistant_message.id],
        payload: %{
          "source" => "negative_catalog_finding",
          "finding" => safe_finding,
          "turn" => turn_payload(turn)
        },
        privacy_class: "derived",
        retention_policy: @retention_policy,
        expires_at: event_expires_at([turn.user_message, turn.assistant_message])
      }
    end)
  end

  defp negative_findings(%Turn{assistant_message: %Message{metadata: metadata}}, opts) do
    opts
    |> Keyword.get(
      :negative_findings,
      get_in(metadata || %{}, ["grounding", "negative_findings"])
    )
    |> List.wrap()
    |> Enum.filter(&is_map/1)
  end

  defp shopper_peer_key(%Session{anonymous_ref: anonymous_ref})
       when is_binary(anonymous_ref) and anonymous_ref != "" do
    "shopper:#{anonymous_ref}"
  end

  defp shopper_peer_key(%Session{public_id: public_id}), do: "shopper_session:#{public_id}"

  defp peer_id(%Peer{id: id}) when is_integer(id), do: id
  defp peer_id(_peer), do: nil

  defp message_payload(%Message{} = message) do
    %{
      "id" => message.id,
      "role" => message.role,
      "sequence" => message.sequence,
      "content_hash" => hash_label(message.content_hash)
    }
  end

  defp assistant_payload(%Message{metadata: metadata}) when is_map(metadata) do
    %{
      "provider" => metadata["provider"],
      "model" => metadata["model"],
      "usage" => %{
        "input_tokens" => metadata["input_tokens"],
        "output_tokens" => metadata["output_tokens"],
        "estimated_cost_micros" => metadata["estimated_cost_micros"]
      },
      "grounding" => safe_grounding(metadata["grounding"])
    }
    |> compact_map()
  end

  defp assistant_payload(_message), do: %{}

  defp turn_payload(%Turn{} = turn) do
    %{
      "id" => turn.id,
      "public_id" => turn.public_id,
      "status" => turn.status,
      "public_status" => turn.public_status,
      "retry_count" => turn.retry_count,
      "runtime_warning_count" => runtime_warning_count(turn.metadata)
    }
    |> compact_map()
  end

  defp runtime_warning_count(%{"runtime_warnings" => warnings}) when is_list(warnings),
    do: length(warnings)

  defp runtime_warning_count(%{runtime_warnings: warnings}) when is_list(warnings),
    do: length(warnings)

  defp runtime_warning_count(_metadata), do: 0

  defp safe_grounding(%{} = grounding) do
    grounding
    |> Map.take(@grounding_fields)
    |> Map.put("presentation", safe_presentation(grounding["presentation"]))
    |> maybe_put_list("citations", safe_public_cards(grounding["citations"]))
    |> compact_map()
  end

  defp safe_grounding(_grounding), do: %{}

  defp safe_presentation(%{} = presentation) do
    presentation
    |> Map.take(["mode"])
    |> compact_map()
  end

  defp safe_presentation(_presentation), do: %{}

  defp safe_public_cards(cards) do
    cards
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn card ->
      card
      |> Map.take(@public_card_fields)
      |> compact_map()
    end)
    |> Enum.reject(&(&1 == %{}))
  end

  defp safe_negative_finding(%{} = finding) do
    finding
    |> Map.take([
      "query",
      "reason",
      "at",
      "retrieval_mode",
      "live_facts_status",
      "trace_public_id"
    ])
    |> Enum.map(fn
      {key, value} when is_binary(value) -> {key, safe_text(value, 240)}
      {key, value} -> {key, value}
    end)
    |> Map.new()
    |> compact_map()
  end

  defp negative_finding_text(%{"query" => query, "reason" => reason})
       when is_binary(query) and is_binary(reason) do
    "Negative catalog finding: #{query} (#{reason})"
    |> safe_text(500)
  end

  defp negative_finding_text(%{"query" => query}) when is_binary(query) do
    "Negative catalog finding: #{query}"
    |> safe_text(500)
  end

  defp negative_finding_text(%{"reason" => reason}) when is_binary(reason) do
    "Negative catalog finding: #{reason}"
    |> safe_text(500)
  end

  defp negative_finding_text(_finding), do: "Negative catalog finding"

  defp reject_unsafe_map(value, path) when is_map(value) do
    Enum.reduce_while(value, :ok, fn {key, child}, :ok ->
      key = to_string(key)

      cond do
        unsafe_key?(key) ->
          {:halt, {:error, {:unsafe_metadata, path <> "." <> key}}}

        is_map(child) or is_list(child) ->
          case reject_unsafe_map(child, path <> "." <> key) do
            :ok -> {:cont, :ok}
            {:error, _reason} = error -> {:halt, error}
          end

        true ->
          {:cont, :ok}
      end
    end)
  end

  defp reject_unsafe_map(values, path) when is_list(values) do
    values
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {value, index}, :ok ->
      case reject_unsafe_map(value, "#{path}[#{index}]") do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp reject_unsafe_map(_value, _path), do: :ok

  defp unsafe_key?(key) do
    String.downcase(key) in @unsafe_keys
  end

  defp event_expires_at(messages) do
    messages
    |> Enum.map(& &1.retention_until)
    |> Enum.filter(&match?(%DateTime{}, &1))
    |> Enum.min_by(&DateTime.to_unix/1, fn ->
      DateTime.add(DateTime.utc_now(:second), 30, :day)
    end)
  end

  defp finding_key(%{} = finding) do
    finding
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
    |> String.slice(0, 22)
  end

  defp hash_label(value) when is_binary(value), do: Base.url_encode64(value, padding: false)
  defp hash_label(_value), do: nil

  defp maybe_put_list(map, _key, []), do: map
  defp maybe_put_list(map, key, value), do: Map.put(map, key, value)

  defp compact_map(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp safe_text(value, max) when is_binary(value) do
    value
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, max)
  end

  defp safe_text(_value, _max), do: nil
end
