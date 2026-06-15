defmodule AgenticAssistantPlatformVe.AgentMemory.Telemetry do
  @moduledoc """
  Allowlisted telemetry and usage-event helpers for AgentMemory.

  AgentMemory status events need tenant and session identifiers for operations,
  but they must never carry raw messages, prompts, provider payloads, tokens, or
  credentials. This module keeps the AgentMemory telemetry surface intentionally
  narrower than the generic app telemetry sanitizer.
  """

  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  @event_prefix [:agentic_assistant_platform_ve, :agent_memory]

  @metadata_keys ~w(
      accepted_count
      agent_memory_session_id
      candidate_count
      chat_session_id
      conclusion_count
      context_manifest_count
      error_type
      event_count
      failure_category
      hard_limit_tokens
      input_tokens
      job_id
      job_kind
      latency_ms
      memory_product
      model
      observation_count
      omitted_layer_count
      operation
      output_tokens
      peer_card_count
      provider
      pruned_count
      queue
      quarantined_count
      reason
      reasoning_attempt_count
      rejected_count
      schema_name
      schema_version
      selected_layer_count
      selected_message_count
      source_end_sequence
      source_event_count
      source_message_count
      source_observation_count
      source_start_sequence
      status
      summary_count
      summary_token_estimate
      tenant_id
      used_tokens
    )

  @usage_metadata_keys ~w(
      accepted_count
      candidate_count
      conclusion_count
      context_manifest_count
      error_type
      event_count
      failure_category
      job_kind
      latency_ms
      memory_product
      observation_count
      omitted_layer_count
      operation
      peer_card_count
      provider
      pruned_count
      queue
      quarantined_count
      reason
      reasoning_attempt_count
      rejected_count
      schema_name
      schema_version
      selected_layer_count
      source_end_sequence
      source_event_count
      source_observation_count
      source_start_sequence
      status
      summary_count
    )

  @usage_statuses ~w(succeeded failed rate_limited blocked skipped)

  def event_prefix, do: @event_prefix

  def execute(event_suffix, measurements \\ %{}, metadata \\ %{}) do
    :telemetry.execute(
      @event_prefix ++ normalize_event_suffix(event_suffix),
      safe_measurements(measurements),
      safe_metadata(metadata)
    )
  end

  def safe_metadata(metadata) when is_list(metadata), do: metadata |> Map.new() |> safe_metadata()

  def safe_metadata(metadata) when is_map(metadata) do
    Enum.reduce(metadata, %{}, fn {key, value}, acc ->
      normalized = key |> to_string() |> String.slice(0, 80)

      if normalized in @metadata_keys do
        Map.put(acc, String.to_existing_atom(normalized), safe_value(value))
      else
        acc
      end
    end)
  end

  def safe_metadata(_metadata), do: %{}

  def safe_measurements(measurements) when is_list(measurements) do
    measurements
    |> Map.new()
    |> safe_measurements()
  end

  def safe_measurements(measurements) when is_map(measurements) do
    Enum.reduce(measurements, %{}, fn
      {key, value}, acc when is_number(value) ->
        Map.put(acc, safe_measurement_key(key), value)

      _other, acc ->
        acc
    end)
  end

  def safe_measurements(_measurements), do: %{}

  def record_usage(%Scope{} = scope, event_suffix, metadata \\ %{}, opts \\ []) do
    metadata = safe_metadata(metadata)
    reference_id = Keyword.get(opts, :reference_id, metadata[:agent_memory_session_id])

    attrs =
      %{
        event_type: usage_event_type(event_suffix),
        source: "agent_memory",
        status: usage_status(metadata[:status]),
        reference_type: Keyword.get(opts, :reference_type, "agent_memory_session"),
        reference_id: reference_id,
        provider: metadata[:provider] || "none",
        model: metadata[:model] || "none",
        error_type: metadata[:error_type],
        input_tokens:
          nonnegative_integer(
            metadata[:input_tokens] || metadata[:used_tokens] || metadata[:hard_limit_tokens]
          ),
        output_tokens: nonnegative_integer(metadata[:output_tokens]),
        metadata: usage_metadata(metadata)
      }
      |> maybe_put(:idempotency_key, Keyword.get(opts, :idempotency_key))

    Usage.record_event(scope, attrs)
  end

  defp normalize_event_suffix(event_suffix) when is_list(event_suffix) do
    Enum.map(event_suffix, &normalize_event_part/1)
  end

  defp normalize_event_suffix(event_suffix), do: [normalize_event_part(event_suffix)]

  defp normalize_event_part(part) when is_atom(part), do: part

  defp normalize_event_part(part) when is_binary(part) do
    part
    |> String.replace("-", "_")
    |> String.to_existing_atom()
  end

  defp safe_measurement_key(key) when is_atom(key), do: key

  defp safe_measurement_key(key) when is_binary(key) do
    key
    |> String.slice(0, 64)
    |> String.to_existing_atom()
  end

  defp safe_measurement_key(key), do: key |> to_string() |> String.to_existing_atom()

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(value) when is_atom(value), do: Atom.to_string(value)

  defp safe_value(values) when is_list(values) do
    Enum.map(values, &safe_value/1)
  end

  defp safe_value(value), do: value |> inspect() |> String.slice(0, 160)

  defp usage_event_type(event_suffix) do
    suffix =
      event_suffix
      |> normalize_event_suffix()
      |> Enum.map(&Atom.to_string/1)
      |> Enum.join(".")

    "agent_memory.#{suffix}"
  end

  defp usage_status(status) when is_binary(status) do
    if status in @usage_statuses, do: status, else: "succeeded"
  end

  defp usage_status(:failed), do: "failed"
  defp usage_status(:skipped), do: "skipped"
  defp usage_status(_status), do: "succeeded"

  defp usage_metadata(metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      normalized = Atom.to_string(key)

      if normalized in @usage_metadata_keys do
        Map.put(acc, normalized, usage_value(value))
      else
        acc
      end
    end)
  end

  defp usage_value(value) when is_binary(value), do: value
  defp usage_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp usage_value(value) when is_float(value), do: value
  defp usage_value(value), do: value |> inspect() |> String.slice(0, 160)

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(value) when is_float(value) and value >= 0, do: trunc(value)
  defp nonnegative_integer(_value), do: 0

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
