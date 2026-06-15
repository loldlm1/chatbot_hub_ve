defmodule AgenticAssistantPlatformVe.AdminOperations.SafeEvidenceFormatter do
  @moduledoc """
  Deterministic formatter for admin-safe evidence structures.

  This module formats already-safe evidence into copyable JSON, XML, text, or
  Markdown. It still applies a final defensive scrub so raw prompt/provider
  fields and credential-shaped values cannot leak through recursive structures.
  """

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer

  @unsafe_exact_keys MapSet.new(~w(
    authorization
    body
    content
    content_redacted
    cookie
    headers
    messages
    prompt
    prompts
    provider_request
    provider_request_body
    provider_response
    provider_response_body
    raw_content
    raw_messages
    raw_prompt
    raw_text
    raw_transcript
    request
    request_body
    response
    response_body
    set_cookie
  ))

  @default_limits %{
    max_depth: 8,
    max_list_items: 80,
    max_map_keys: 120,
    max_output_chars: 16_000,
    max_string_chars: 2_000
  }

  @type formatted :: %{
          format: atom(),
          label: String.t(),
          state: :available | :truncated | :unavailable,
          content: String.t(),
          bytes: non_neg_integer(),
          truncated?: boolean(),
          unavailable_reason: String.t() | nil
        }

  @spec format(any(), keyword()) :: formatted()
  def format(value, opts \\ []) do
    opts = Keyword.put_new(opts, :format, :json)

    case normalize_format(Keyword.fetch!(opts, :format)) do
      :json -> json(value, opts)
      :xml -> xml(value, opts)
      :text -> text(value, opts)
      :markdown -> markdown(value, opts)
    end
  end

  @spec json(any(), keyword()) :: formatted()
  def json(value, opts \\ []) do
    {safe_value, meta} = safe_value(value, limits(opts), [])

    :json
    |> result("JSON", encode_json(safe_value, 0), meta, opts)
  end

  @spec xml(any(), keyword()) :: formatted()
  def xml(value, opts \\ []) do
    if safe_structure?(value) do
      {safe_value, meta} = safe_value(value, limits(opts), [])
      root = opts |> Keyword.get(:root, "evidence") |> normalize_xml_tag()

      :xml
      |> result("XML", encode_xml(root, safe_value, 0), meta, opts)
    else
      unavailable(:xml, "XML", "XML evidence requires a safe map or list structure.")
    end
  end

  @spec text(any(), keyword()) :: formatted()
  def text(value, opts \\ []) do
    {safe_value, meta} = safe_value(value, limits(opts), [])

    :text
    |> result("TEXT", encode_text(safe_value), meta, opts)
  end

  @spec markdown(any(), keyword()) :: formatted()
  def markdown(value, opts \\ []) do
    {safe_value, meta} = safe_value(value, limits(opts), [])

    :markdown
    |> result("Markdown", encode_markdown(safe_value, 0), meta, opts)
  end

  defp limits(opts), do: Map.merge(@default_limits, Map.new(opts))

  defp safe_structure?(value), do: is_map(value) or is_list(value)

  defp safe_value(value, limits, path) do
    do_safe_value(value, limits, path, 0)
  end

  defp do_safe_value(_value, %{max_depth: max_depth}, _path, depth) when depth > max_depth do
    {%{"_truncated" => "max_depth"}, %{truncated?: true}}
  end

  defp do_safe_value(%DateTime{} = value, _limits, _path, _depth),
    do: {DateTime.to_iso8601(value), %{}}

  defp do_safe_value(%NaiveDateTime{} = value, _limits, _path, _depth),
    do: {NaiveDateTime.to_iso8601(value), %{}}

  defp do_safe_value(%{} = value, limits, path, depth) do
    {entries, dropped_entries} =
      value
      |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
      |> Enum.split(limits.max_map_keys)

    dropped_count = length(dropped_entries)

    {safe_entries, meta} =
      Enum.reduce(entries, {[], truncation_meta(dropped_count)}, fn {key, item}, {rows, meta} ->
        safe_key = key |> to_string() |> String.slice(0, 120)
        normalized_key = JSONSanitizer.normalize_key(safe_key)

        if unsafe_key?(normalized_key) do
          row = {safe_key, %{"_unavailable" => "unsafe_field_omitted"}}
          {[row | rows], merge_meta(meta, %{unavailable?: true})}
        else
          {safe_item, item_meta} = do_safe_value(item, limits, [safe_key | path], depth + 1)

          {[{safe_key, safe_item} | rows], merge_meta(meta, item_meta)}
        end
      end)

    {safe_entries |> Enum.reverse() |> Map.new(), meta}
  end

  defp do_safe_value(values, limits, path, depth) when is_list(values) do
    {items, dropped_items} = Enum.split(values, limits.max_list_items)
    dropped_count = length(dropped_items)

    {safe_items, meta} =
      Enum.reduce(items, {[], truncation_meta(dropped_count)}, fn item, {rows, meta} ->
        {safe_item, item_meta} = do_safe_value(item, limits, path, depth + 1)

        {[safe_item | rows], merge_meta(meta, item_meta)}
      end)

    safe_items = Enum.reverse(safe_items)

    safe_items =
      if dropped_count > 0 do
        safe_items ++ [%{"_truncated" => "list_item_limit", "omitted_count" => dropped_count}]
      else
        safe_items
      end

    {safe_items, meta}
  end

  defp do_safe_value(value, limits, path, _depth) when is_binary(value) do
    value =
      value
      |> JSONSanitizer.redact_string(path)
      |> normalize_text()

    if String.length(value) > limits.max_string_chars do
      {String.slice(value, 0, limits.max_string_chars) <> " ... [truncated]", %{truncated?: true}}
    else
      {value, %{}}
    end
  end

  defp do_safe_value(value, _limits, _path, _depth)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: {value, %{}}

  defp do_safe_value(value, _limits, _path, _depth) when is_atom(value),
    do: {to_string(value), %{}}

  defp do_safe_value(_value, _limits, _path, _depth),
    do: {%{"_unavailable" => "unsupported_value"}, %{unavailable?: true}}

  defp unsafe_key?(key) do
    key in @unsafe_exact_keys or JSONSanitizer.sensitive_key?(key) or
      JSONSanitizer.hidden_reasoning_key?(key)
  end

  defp truncation_meta(count) when count > 0, do: %{truncated?: true}
  defp truncation_meta(_count), do: %{}

  defp merge_meta(left, right), do: Map.merge(left, right, fn _key, a, b -> a || b end)

  defp result(format, label, content, meta, opts) do
    content = normalize_output(content)
    limit = Keyword.get(opts, :max_output_chars, @default_limits.max_output_chars)
    too_long? = String.length(content) > limit

    content =
      if too_long? do
        String.slice(content, 0, limit) <> "\n[truncated]"
      else
        content
      end

    truncated? = Map.get(meta, :truncated?, false) or too_long?
    unavailable? = Map.get(meta, :unavailable?, false)

    %{
      format: format,
      label: label,
      state: if(truncated?, do: :truncated, else: :available),
      content: content,
      bytes: byte_size(content),
      truncated?: truncated?,
      unavailable_reason:
        if(unavailable?, do: "Unsafe or unsupported fields were omitted.", else: nil)
    }
  end

  defp unavailable(format, label, reason) do
    %{
      format: format,
      label: label,
      state: :unavailable,
      content: "Unavailable: #{reason}",
      bytes: byte_size(reason),
      truncated?: false,
      unavailable_reason: reason
    }
  end

  defp encode_json(%{} = value, level) do
    if map_size(value) == 0 do
      "{}"
    else
      entries =
        value
        |> Enum.sort_by(fn {key, _value} -> key end)
        |> Enum.map_join(",\n", fn {key, item} ->
          "#{indent(level + 1)}#{Jason.encode!(key)}: #{encode_json(item, level + 1)}"
        end)

      "{\n#{entries}\n#{indent(level)}}"
    end
  end

  defp encode_json(values, level) when is_list(values) do
    if values == [] do
      "[]"
    else
      entries =
        values
        |> Enum.map_join(",\n", fn item ->
          "#{indent(level + 1)}#{encode_json(item, level + 1)}"
        end)

      "[\n#{entries}\n#{indent(level)}]"
    end
  end

  defp encode_json(value, _level), do: Jason.encode!(value)

  defp encode_xml(tag, %{} = value, level) do
    children =
      value
      |> Enum.sort_by(fn {key, _value} -> key end)
      |> Enum.map(fn {key, item} -> encode_xml(key, item, level + 1) end)
      |> Enum.reject(&(&1 == ""))

    xml_node(tag, children, level)
  end

  defp encode_xml(tag, values, level) when is_list(values) do
    children =
      values
      |> Enum.map(&encode_xml("item", &1, level + 1))
      |> Enum.reject(&(&1 == ""))

    xml_node(tag, children, level)
  end

  defp encode_xml(tag, value, level) when value in [nil, "", [], %{}],
    do: xml_node(tag, [], level)

  defp encode_xml(tag, value, level) do
    "#{indent(level)}<#{normalize_xml_tag(tag)}>#{xml_escape(value)}</#{normalize_xml_tag(tag)}>"
  end

  defp xml_node(tag, [], level), do: "#{indent(level)}<#{normalize_xml_tag(tag)} />"

  defp xml_node(tag, children, level) do
    tag = normalize_xml_tag(tag)
    "#{indent(level)}<#{tag}>\n#{Enum.join(children, "\n")}\n#{indent(level)}</#{tag}>"
  end

  defp encode_text(%{} = value) do
    value
    |> flatten_text([])
    |> Enum.map_join("\n", fn {path, item} -> "#{Enum.join(path, ".")}: #{item}" end)
  end

  defp encode_text(values) when is_list(values) do
    values
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn {item, index} -> "#{index}. #{encode_text(item)}" end)
  end

  defp encode_text(value), do: scalar(value)

  defp flatten_text(%{} = value, path) do
    value
    |> Enum.sort_by(fn {key, _value} -> key end)
    |> Enum.flat_map(fn {key, item} -> flatten_text(item, path ++ [key]) end)
  end

  defp flatten_text(values, path) when is_list(values) do
    values
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {item, index} ->
      flatten_text(item, path ++ [Integer.to_string(index)])
    end)
  end

  defp flatten_text(value, path), do: [{path, scalar(value)}]

  defp encode_markdown(%{} = value, level) do
    value
    |> Enum.sort_by(fn {key, _value} -> key end)
    |> Enum.map_join("\n", fn {key, item} -> markdown_row(key, item, level) end)
  end

  defp encode_markdown(values, level) when is_list(values) do
    values
    |> Enum.map_join("\n", fn item -> markdown_row("item", item, level) end)
  end

  defp encode_markdown(value, _level), do: scalar(value)

  defp markdown_row(key, %{} = value, level),
    do: "#{indent(level)}- #{key}:\n#{encode_markdown(value, level + 1)}"

  defp markdown_row(key, values, level) when is_list(values),
    do: "#{indent(level)}- #{key}:\n#{encode_markdown(values, level + 1)}"

  defp markdown_row(key, value, level), do: "#{indent(level)}- #{key}: #{scalar(value)}"

  defp scalar(nil), do: "null"
  defp scalar(value) when is_binary(value), do: value
  defp scalar(value) when is_integer(value), do: Integer.to_string(value)

  defp scalar(value) when is_float(value),
    do: :erlang.float_to_binary(value, [:compact, decimals: 8])

  defp scalar(value) when is_boolean(value), do: to_string(value)
  defp scalar(value), do: inspect(value)

  defp normalize_text(value) do
    value
    |> String.replace("\r\n", "\n")
    |> String.replace("\r", "\n")
    |> String.trim()
  end

  defp normalize_output(value), do: String.trim_trailing(value)

  defp normalize_format(format) when is_atom(format) do
    format |> Atom.to_string() |> normalize_format()
  end

  defp normalize_format(format) when is_binary(format) do
    case String.downcase(format) do
      "xml" -> :xml
      "text" -> :text
      "markdown" -> :markdown
      "md" -> :markdown
      _format -> :json
    end
  end

  defp normalize_format(_format), do: :json

  defp normalize_xml_tag(tag) do
    tag =
      tag
      |> to_string()
      |> String.trim()
      |> String.replace(~r/[^A-Za-z0-9_.:-]+/, "_")
      |> String.replace(~r/^([^A-Za-z_])/, "_\\1")

    if tag == "", do: "field", else: tag
  end

  defp xml_escape(value) do
    value
    |> scalar()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&apos;")
  end

  defp indent(level), do: String.duplicate("  ", level)
end
