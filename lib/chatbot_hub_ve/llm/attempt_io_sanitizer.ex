defmodule ChatbotHubVe.LLM.AttemptIOSanitizer do
  @moduledoc """
  Sanitizes provider request/response payloads before short-lived persistence.

  The output is intended for authenticated admin debugging. It preserves provider
  request/response structure while removing credentials and hidden reasoning.
  """

  alias ChatbotHubVe.Audit.JSONSanitizer

  @max_string_chars 8_000
  @max_list_items 200
  @max_map_keys 200
  @max_encoded_bytes 200_000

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

  defp sanitize_value(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> truncate_string()
  end

  defp sanitize_value(value, _path)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: value

  defp sanitize_value(value, _path), do: value |> inspect() |> truncate_string()

  defp ensure_map(%{} = value), do: value
  defp ensure_map(value), do: %{"value" => value}

  defp sensitive_key?(key), do: JSONSanitizer.sensitive_key?(key)
  defp hidden_reasoning_key?(key), do: JSONSanitizer.hidden_reasoning_key?(key)
  defp hidden_reasoning_value?(value), do: JSONSanitizer.hidden_reasoning_value?(value)
  defp reasoning_metadata(value), do: JSONSanitizer.reasoning_metadata(value)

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
