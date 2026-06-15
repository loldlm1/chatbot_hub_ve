defmodule AgenticAssistantPlatformVe.Telemetry do
  @sensitive_keys ~w(
    prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password
    credential credentials authorization bearer cookie session
  )

  def execute(event_name, measurements, metadata \\ [])
      when is_list(event_name) and is_map(measurements) do
    :telemetry.execute(event_name, measurements, safe_metadata(metadata))
  end

  def safe_metadata(metadata) when is_list(metadata), do: metadata |> Map.new() |> safe_metadata()

  def safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {safe_key(key), safe_value(value)} end)
    |> Enum.reject(fn {key, _value} -> sensitive_key?(key) end)
    |> Map.new()
  end

  def safe_metadata(_metadata), do: %{}

  defp safe_key(key), do: key |> to_string() |> String.slice(0, 64)

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(value) when is_atom(value), do: Atom.to_string(value)
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 160)

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()
    Enum.any?(@sensitive_keys, &String.contains?(normalized, &1))
  end
end
