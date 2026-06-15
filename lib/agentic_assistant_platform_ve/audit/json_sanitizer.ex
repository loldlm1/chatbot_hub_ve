defmodule AgenticAssistantPlatformVe.Audit.JSONSanitizer do
  @moduledoc """
  Path-aware sanitizer for admin JSON audit payloads.

  Chat message redaction is intentionally aggressive. Audit JSON also contains
  machine ids, model slugs, provider labels, token budgets, and timestamps that
  must remain debuggable. This module redacts secrets everywhere, redacts PII in
  natural-language fields, and preserves machine/debug strings.
  """

  alias AgenticAssistantPlatformVe.Chat.Redactor

  @token_regex ~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}|aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i
  @secret_assignment_regex ~r/\b(password|secret|api[_-]?key|token)\s*[:=]\s*[^,\s]+/i
  @email_regex ~r/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i

  @credential_key_regex ~r/(authorization|api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|secret|password|credential|cookie|set-cookie|bearer)/i

  @safe_token_keys MapSet.new(~w(
    cached_tokens
    completion_tokens
    completion_tokens_details
    input_token_estimate
    input_tokens
    max_completion_tokens
    max_output_tokens
    max_tokens
    output_tokens
    prompt_token_estimate
    prompt_tokens
    prompt_tokens_details
    reasoning_tokens
    summary_max_tokens
    token_count
    token_estimate
    tool_token_estimate
    total_tokens
  ))

  @hidden_reasoning_keys MapSet.new(~w(
    hidden_reasoning
    reasoning_content
    reasoning_details
    reasoning_trace
    thinking
    thoughts
  ))

  @machine_keys MapSet.new(~w(
    attempt_id
    body_id
    created
    endpoint_id
    external_id
    finish_reason
    generation_id
    id
    inserted_at
    model
    model_permaslug
    native_finish_reason
    object
    openrouter_endpoint_id
    openrouter_model_permaslug
    openrouter_provider_name
    provider
    provider_body_id
    provider_generation_id
    provider_id
    provider_name
    public_id
    request_id
    response_id
    role
    route_candidate_id
    route_id
    sha
    sha256
    sku
    status
    updated_at
    workflow_phase
  ))

  @text_keys MapSet.new(~w(
    answer
    answer_text
    assistant_response
    clarification_question
    conclusion
    conclusion_redacted
    content
    description
    detail
    details
    error
    latest_user_message
    message
    output_excerpt_redacted
    query
    query_redacted
    reason
    response
    simple_answer_text
    summary
    text
    tool_loop_conclusion
    user_message
  ))

  @default_max_string_chars 8_000
  @default_max_list_items 200
  @default_max_map_keys 200

  def sanitize(value, opts \\ []) do
    limits = %{
      max_string_chars: Keyword.get(opts, :max_string_chars, @default_max_string_chars),
      max_list_items: Keyword.get(opts, :max_list_items, @default_max_list_items),
      max_map_keys: Keyword.get(opts, :max_map_keys, @default_max_map_keys)
    }

    sanitize_value(value, [], limits)
  end

  def sensitive_key?(key) do
    key = normalize_key(key)

    cond do
      key in @safe_token_keys -> false
      Regex.match?(@credential_key_regex, key) -> true
      Regex.match?(~r/(^|[_-])token($|[_-])/, key) -> true
      true -> false
    end
  end

  def hidden_reasoning_key?(key), do: normalize_key(key) in @hidden_reasoning_keys

  def hidden_reasoning_value?(value) when is_binary(value), do: String.trim(value) != ""

  def hidden_reasoning_value?(%{} = value) do
    value
    |> Map.keys()
    |> Enum.map(&normalize_key/1)
    |> Enum.any?(&(&1 in ["content", "text", "summary", "details"]))
  end

  def hidden_reasoning_value?(value) when is_list(value), do: value != []
  def hidden_reasoning_value?(_value), do: false

  def reasoning_metadata(value) when is_binary(value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "string",
      "length" => String.length(value)
    }
  end

  def reasoning_metadata(values) when is_list(values) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "list",
      "count" => length(values)
    }
  end

  def reasoning_metadata(%{} = value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "map",
      "keys" => value |> Map.keys() |> Enum.map(&normalize_key/1) |> Enum.take(20)
    }
  end

  def reasoning_metadata(value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => value |> inspect() |> String.slice(0, 40)
    }
  end

  def redact_string(value, path \\ [])

  def redact_string(value, path) when is_binary(value) do
    cond do
      machine_key_path?(path) ->
        redact_machine_string(value)

      text_path?(path) ->
        redact_text_string(value)

      true ->
        redact_low_false_positive_string(value)
    end
  end

  def redact_string(value, _path), do: value

  def redact_text_string(value) when is_binary(value) do
    value
    |> Redactor.redact()
    |> elem(0)
  end

  def redact_machine_string(value) when is_binary(value), do: redact_secret_string(value)

  def redact_low_false_positive_string(value) when is_binary(value) do
    value
    |> redact_secret_string()
    |> then(&Regex.replace(@email_regex, &1, "[EMAIL]"))
  end

  defp redact_secret_string(value) do
    value
    |> then(&Regex.replace(@token_regex, &1, "[TOKEN]"))
    |> then(
      &Regex.replace(@secret_assignment_regex, &1, fn _match, key ->
        "#{key}: [REDACTED]"
      end)
    )
  end

  defp text_path?(path) do
    path
    |> Enum.map(&normalize_key/1)
    |> Enum.any?(&(&1 in @text_keys))
  end

  defp machine_key_path?([key | _path]) do
    key = normalize_key(key)

    key in @machine_keys or String.ends_with?(key, "_id") or String.ends_with?(key, "_ids") or
      String.ends_with?(key, "_sha") or String.ends_with?(key, "_sha256") or
      String.ends_with?(key, "_hash") or String.contains?(key, "permaslug")
  end

  defp machine_key_path?(_path), do: false

  def normalize_key(key), do: key |> to_string() |> String.downcase() |> String.slice(0, 120)

  defp sanitize_value(%DateTime{} = value, _path, _limits), do: DateTime.to_iso8601(value)

  defp sanitize_value(%NaiveDateTime{} = value, _path, _limits),
    do: NaiveDateTime.to_iso8601(value)

  defp sanitize_value(%Date{} = value, _path, _limits), do: Date.to_iso8601(value)

  defp sanitize_value(%{} = map, path, limits) do
    map
    |> Enum.take(limits.max_map_keys)
    |> Map.new(fn {key, value} ->
      key = key |> to_string() |> String.slice(0, 120)

      cond do
        sensitive_key?(key) ->
          {key, "[REDACTED]"}

        hidden_reasoning_key?(key) ->
          {key, reasoning_metadata(value)}

        normalize_key(key) == "reasoning" and hidden_reasoning_value?(value) ->
          {key, reasoning_metadata(value)}

        true ->
          {key, sanitize_value(value, [key | path], limits)}
      end
    end)
  end

  defp sanitize_value(values, path, limits) when is_list(values) do
    values
    |> Enum.take(limits.max_list_items)
    |> Enum.map(&sanitize_value(&1, path, limits))
  end

  defp sanitize_value(value, path, limits) when is_binary(value) do
    value
    |> redact_string(path)
    |> String.slice(0, limits.max_string_chars)
  end

  defp sanitize_value(value, _path, _limits)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: value

  defp sanitize_value(value, _path, limits),
    do: value |> inspect() |> String.slice(0, limits.max_string_chars)
end
