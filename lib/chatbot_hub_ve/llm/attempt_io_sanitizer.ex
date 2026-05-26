defmodule ChatbotHubVe.LLM.AttemptIOSanitizer do
  @moduledoc """
  Sanitizes provider request/response payloads before short-lived persistence.

  The output is intended for authenticated admin debugging. It preserves provider
  request/response structure while removing credentials and hidden reasoning.
  """

  alias ChatbotHubVe.Chat.Redactor

  @max_string_chars 8_000
  @max_list_items 200
  @max_map_keys 200
  @max_encoded_bytes 200_000

  @sensitive_key_regex ~r/(authorization|api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|token|secret|password|credential|cookie|set-cookie|bearer)/i
  @reasoning_text_keys ~w(
    reasoning_content
    reasoning_details
    reasoning_trace
    hidden_reasoning
    thinking
    thoughts
  )
  @safe_token_usage_keys ~w(
    total_tokens
    prompt_tokens
    completion_tokens
    input_tokens
    output_tokens
    prompt_tokens_details
    completion_tokens_details
    cached_tokens
    reasoning_tokens
  )

  def sanitize(payload, opts \\ []) do
    max_encoded_bytes = Keyword.get(opts, :max_encoded_bytes, @max_encoded_bytes)

    sanitized =
      payload
      |> sanitize_value([])
      |> ensure_map()

    encoded = Jason.encode!(sanitized)

    sanitized =
      if byte_size(encoded) > max_encoded_bytes do
        %{
          "_audit_truncated" => true,
          "_encoded_excerpt" => String.slice(encoded, 0, max_encoded_bytes),
          "_original_sanitized_bytes" => byte_size(encoded)
        }
      else
        sanitized
      end

    encoded = Jason.encode!(sanitized)

    %{
      payload: sanitized,
      sha256: sha256(encoded),
      bytes: byte_size(encoded),
      truncated?: Map.get(sanitized, "_audit_truncated") == true
    }
  end

  defp sanitize_value(%{} = map, path) do
    map
    |> Enum.take(@max_map_keys)
    |> Map.new(fn {key, value} ->
      key = normalize_key(key)

      cond do
        sensitive_key?(key) ->
          {key, "[REDACTED]"}

        hidden_reasoning_key?(key) ->
          {key, reasoning_metadata(value)}

        key == "reasoning" and hidden_reasoning_value?(value) ->
          {key, reasoning_metadata(value)}

        true ->
          {key, sanitize_value(value, [key | path])}
      end
    end)
    |> maybe_put_map_truncation(map)
  end

  defp sanitize_value(values, path) when is_list(values) do
    values
    |> Enum.take(@max_list_items)
    |> Enum.map(&sanitize_value(&1, path))
    |> maybe_put_list_truncation(values)
  end

  defp sanitize_value(value, _path) when is_binary(value) do
    value
    |> Redactor.redact()
    |> elem(0)
    |> truncate_string()
  end

  defp sanitize_value(value, _path)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: value

  defp sanitize_value(value, _path), do: value |> inspect() |> truncate_string()

  defp ensure_map(%{} = value), do: value
  defp ensure_map(value), do: %{"value" => value}

  defp sensitive_key?(key) when key in @safe_token_usage_keys, do: false
  defp sensitive_key?(key), do: Regex.match?(@sensitive_key_regex, key)
  defp hidden_reasoning_key?(key), do: key in @reasoning_text_keys

  defp hidden_reasoning_value?(value) when is_binary(value), do: String.trim(value) != ""

  defp hidden_reasoning_value?(%{} = value) do
    value
    |> Map.keys()
    |> Enum.map(&normalize_key/1)
    |> Enum.any?(&(&1 in ["content", "text", "summary", "details"]))
  end

  defp hidden_reasoning_value?(value) when is_list(value), do: value != []
  defp hidden_reasoning_value?(_value), do: false

  defp reasoning_metadata(value) when is_binary(value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "string",
      "length" => String.length(value)
    }
  end

  defp reasoning_metadata(values) when is_list(values) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "list",
      "count" => length(values)
    }
  end

  defp reasoning_metadata(%{} = value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => "map",
      "keys" => value |> Map.keys() |> Enum.map(&normalize_key/1) |> Enum.take(20)
    }
  end

  defp reasoning_metadata(value) do
    %{
      "_redacted" => "hidden_reasoning",
      "type" => value |> inspect() |> String.slice(0, 40)
    }
  end

  defp maybe_put_map_truncation(sanitized, original) when map_size(original) > @max_map_keys do
    Map.put(sanitized, "_audit_truncated_keys", map_size(original) - @max_map_keys)
  end

  defp maybe_put_map_truncation(sanitized, _original), do: sanitized

  defp maybe_put_list_truncation(sanitized, original) when length(original) > @max_list_items do
    sanitized ++ [%{"_audit_truncated_items" => length(original) - @max_list_items}]
  end

  defp maybe_put_list_truncation(sanitized, _original), do: sanitized

  defp truncate_string(value) when byte_size(value) > @max_string_chars do
    String.slice(value, 0, @max_string_chars) <> "\n[TRUNCATED]"
  end

  defp truncate_string(value), do: value

  defp normalize_key(key), do: key |> to_string() |> String.slice(0, 120)

  defp sha256(value) when is_binary(value),
    do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
