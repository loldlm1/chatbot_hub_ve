defmodule AgenticAssistantPlatformVe.Chat.PromptXml do
  @moduledoc """
  Small renderer for trusted model-facing prompt context.

  Internal contracts can stay maps/JSONB, but prompt layers should be readable
  XML-native sections. This module escapes text, omits empty values, and keeps
  deterministic ordering for tests and audit views.
  """

  @empty_values [nil, "", [], %{}]

  def render(tag, payload, opts \\ []) when is_binary(tag) do
    item_tags = Keyword.get(opts, :item_tags, %{}) |> normalize_item_tags()
    attributes = Keyword.get(opts, :attributes, %{})
    content = content_xml(payload, item_tags)

    wrap(tag, content, attributes)
  end

  def fragment(payload, opts \\ []) do
    item_tags = Keyword.get(opts, :item_tags, %{}) |> normalize_item_tags()
    content_xml(payload, item_tags)
  end

  def rules(tag, rules, opts \\ []) when is_binary(tag) and is_list(rules) do
    attributes = Keyword.get(opts, :attributes, %{})

    content =
      rules
      |> Enum.map(&safe_text/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map_join("\n", &wrap("rule", escape(&1)))

    wrap(tag, content, attributes)
  end

  def rule_fragment(rules) when is_list(rules) do
    rules
    |> Enum.map(&safe_text/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map_join("\n", &wrap("rule", escape(&1)))
  end

  def items(tag, items, opts \\ []) when is_binary(tag) and is_list(items) do
    item_tag = Keyword.get(opts, :item_tag, "item")
    attributes = Keyword.get(opts, :attributes, %{})
    item_tags = Keyword.get(opts, :item_tags, %{}) |> normalize_item_tags()

    content =
      items
      |> Enum.map(&node_xml(item_tag, &1, item_tags))
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("\n")

    wrap(tag, content, attributes)
  end

  def escape(value) when is_binary(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&apos;")
  end

  def escape(value), do: value |> to_string() |> escape()

  defp content_xml(%{} = payload, item_tags) do
    payload
    |> Enum.reject(fn {_key, value} -> value in @empty_values end)
    |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
    |> Enum.map(fn {key, value} -> node_xml(key, value, item_tags) end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp content_xml(values, item_tags) when is_list(values) do
    values
    |> Enum.map(&node_xml("item", &1, item_tags))
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp content_xml(value, _item_tags) when value in @empty_values, do: ""
  defp content_xml(value, _item_tags), do: escape(scalar(value))

  defp node_xml(key, value, _item_tags) when value in @empty_values do
    _key = key
    ""
  end

  defp node_xml(key, %{} = value, item_tags) do
    content = content_xml(value, item_tags)

    wrap(key, content)
  end

  defp node_xml(key, values, item_tags) when is_list(values) do
    tag = normalize_tag(key)
    item_tag = Map.get(item_tags, tag, "item")

    content =
      values
      |> Enum.map(&node_xml(item_tag, &1, item_tags))
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("\n")

    wrap(tag, content)
  end

  defp node_xml(key, value, _item_tags), do: wrap(key, escape(scalar(value)))

  defp wrap(tag, content), do: wrap(tag, content, %{})
  defp wrap(_tag, "", _attributes), do: ""

  defp wrap(tag, content, attributes) do
    tag = normalize_tag(tag)
    attrs = attribute_xml(attributes)

    if multiline_content?(content) do
      "<#{tag}#{attrs}>\n#{content}\n</#{tag}>"
    else
      "<#{tag}#{attrs}>#{content}</#{tag}>"
    end
  end

  defp multiline_content?(content),
    do: String.starts_with?(content, "<") or String.contains?(content, "\n")

  defp attribute_xml(attributes) when is_map(attributes) do
    attributes
    |> Enum.reject(fn {_key, value} -> value in @empty_values end)
    |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
    |> Enum.map_join("", fn {key, value} ->
      " #{normalize_tag(key)}=\"#{escape(scalar(value))}\""
    end)
  end

  defp attribute_xml(_attributes), do: ""

  defp normalize_item_tags(item_tags) when is_map(item_tags) do
    Map.new(item_tags, fn {key, value} ->
      {normalize_tag(key), normalize_tag(value)}
    end)
  end

  defp normalize_item_tags(_item_tags), do: %{}

  defp normalize_tag(tag) do
    tag =
      tag
      |> to_string()
      |> String.trim()
      |> String.replace(~r/[^A-Za-z0-9_.:-]+/, "_")
      |> String.replace(~r/^([^A-Za-z_])/, "_\\1")

    if tag == "", do: "field", else: tag
  end

  defp scalar(value) when is_binary(value), do: value
  defp scalar(value) when is_integer(value), do: Integer.to_string(value)

  defp scalar(value) when is_float(value),
    do: :erlang.float_to_binary(value, [:compact, decimals: 8])

  defp scalar(value) when is_boolean(value), do: to_string(value)
  defp scalar(value), do: value |> inspect() |> String.slice(0, 1_000)

  defp safe_text(value) when is_binary(value), do: String.trim(value)
  defp safe_text(_value), do: ""
end
