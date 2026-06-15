defmodule AgenticAssistantPlatformVe.RAG.ChunkText do
  @sensitive_key_fragments ~w(
    api apikey authorization bearer credential key password secret token
  )

  def normalize(text) when is_binary(text) do
    text
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  def normalize(_text), do: ""

  def hash(text) when is_binary(text), do: :crypto.hash(:sha256, text)

  def safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reject(fn {key, value} -> sensitive_key?(key) or blank?(value) end)
    |> Map.new(fn {key, value} -> {to_string(key), safe_value(value)} end)
  end

  def safe_metadata(_metadata), do: %{}

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(%Decimal{} = value), do: Decimal.to_string(value)
  defp safe_value(value) when is_float(value), do: value

  defp safe_value(value) when is_list(value) do
    value
    |> Enum.take(20)
    |> Enum.map(&safe_value/1)
  end

  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value), do: value |> inspect(limit: 20) |> String.slice(0, 500)

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()
    Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1))
  end

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?([]), do: true
  defp blank?(%{}), do: true
  defp blank?(_value), do: false
end
