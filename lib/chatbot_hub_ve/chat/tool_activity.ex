defmodule ChatbotHubVe.Chat.ToolActivity do
  @moduledoc false

  alias ChatbotHubVe.Chat.Redactor

  @max_chars 140
  @fallback_text "Estoy revisando informacion disponible para responder mejor."

  def fallback_text, do: @fallback_text

  def public_text(value, opts \\ []) do
    value
    |> sanitize_text()
    |> case do
      "" ->
        if Keyword.get(opts, :fallback, true), do: @fallback_text, else: ""

      text ->
        text
    end
  end

  def metadata(value, opts \\ []) do
    case public_text(value, opts) do
      "" -> %{}
      text -> %{"tool_activity_text" => text}
    end
  end

  def put_metadata(metadata, value, opts \\ [])

  def put_metadata(metadata, value, opts) when is_map(metadata) do
    Map.merge(metadata, metadata(value, opts))
  end

  def put_metadata(_metadata, value, opts), do: metadata(value, opts)

  def clear_metadata(metadata) when is_map(metadata),
    do: Map.drop(metadata, ["tool_activity_text"])

  def clear_metadata(_metadata), do: %{}

  defp sanitize_text(value) when is_binary(value) do
    value
    |> String.trim()
    |> Redactor.redact()
    |> elem(0)
    |> String.replace(~r/\s+/, " ")
    |> String.slice(0, @max_chars)
    |> String.trim()
  end

  defp sanitize_text(_value), do: ""
end
