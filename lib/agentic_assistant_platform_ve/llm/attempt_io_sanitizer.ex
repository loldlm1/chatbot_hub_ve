defmodule AgenticAssistantPlatformVe.LLM.AttemptIOSanitizer do
  @moduledoc """
  Projects provider payloads into body-free structural audit metadata.

  Prompt text, assistant output, tool arguments/results, hidden reasoning, and
  provider error bodies are never returned for persistence.
  """

  @max_encoded_bytes 200_000
  @usage_keys ~w(
    prompt_tokens
    completion_tokens
    total_tokens
    input_tokens
    output_tokens
    cached_tokens
    reasoning_tokens
  )
  @numeric_request_keys ~w(
    max_tokens
    max_completion_tokens
    temperature
    top_p
    seed
  )

  def sanitize(payload, opts \\ []) do
    encoded = encode(payload)
    max_encoded_bytes = Keyword.get(opts, :max_encoded_bytes, @max_encoded_bytes)
    truncated? = byte_size(encoded) > max_encoded_bytes

    projected =
      payload
      |> project(Keyword.get(opts, :kind, :generic))
      |> maybe_mark_oversized(truncated?)

    %{
      payload: projected,
      sha256: sha256(encoded),
      bytes: byte_size(encoded),
      truncated?: truncated?
    }
  end

  defp project(%{} = payload, :request) do
    %{
      "model" => safe_identifier(value(payload, "model"), 220),
      "models" => safe_identifiers(value(payload, "models"), 12, 220),
      "stream" => boolean(value(payload, "stream")),
      "message_count" => list_count(value(payload, "messages")),
      "message_roles" => message_role_counts(value(payload, "messages")),
      "tool_count" => list_count(value(payload, "tools")),
      "tool_names" => tool_names(value(payload, "tools")),
      "plugins" => recognized_plugins(value(payload, "plugins")),
      "response_format" => response_format(value(payload, "response_format")),
      "structured_outputs" => boolean(value(payload, "structured_outputs")),
      "provider" => provider_controls(value(payload, "provider"))
    }
    |> put_numeric_request_fields(payload)
    |> compact()
  end

  defp project(%{} = payload, :response) do
    %{
      "choice_count" => list_count(value(payload, "choices")),
      "finish_reasons" => finish_reasons(value(payload, "choices")),
      "usage" => usage(value(payload, "usage")),
      "provider_response_count" => list_count(value(payload, "provider_responses"))
    }
    |> compact()
  end

  defp project(%{} = payload, :error) do
    %{
      "body_present" => map_size(payload) > 0,
      "error_object_present" => is_map(value(payload, "error")),
      "status" => nonnegative_integer(value(payload, "status"))
    }
    |> compact()
  end

  defp project(%{} = payload, _kind) do
    %{
      "body_present" => map_size(payload) > 0,
      "shape" => "map"
    }
  end

  defp project(payload, _kind) do
    %{
      "body_present" => not is_nil(payload),
      "shape" => shape(payload)
    }
  end

  defp put_numeric_request_fields(projected, payload) do
    Enum.reduce(@numeric_request_keys, projected, fn key, result ->
      case number(value(payload, key)) do
        nil -> result
        numeric -> Map.put(result, key, numeric)
      end
    end)
  end

  defp message_role_counts(messages) when is_list(messages) do
    messages
    |> Enum.reduce(%{}, fn
      %{} = message, counts ->
        case safe_role(value(message, "role")) do
          nil -> counts
          role -> Map.update(counts, role, 1, &(&1 + 1))
        end

      _message, counts ->
        counts
    end)
  end

  defp message_role_counts(_messages), do: %{}

  defp safe_role(role) when role in ["system", "developer", "user", "assistant", "tool"],
    do: role

  defp safe_role(_role), do: nil

  defp tool_names(tools) when is_list(tools) do
    tools
    |> Enum.map(fn
      %{} = tool ->
        function = value(tool, "function")
        safe_identifier(is_map(function) && value(function, "name"), 120)

      _tool ->
        nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(40)
  end

  defp tool_names(_tools), do: []

  defp recognized_plugins(plugins) when is_list(plugins) do
    if Enum.any?(plugins, fn
         %{} = plugin -> value(plugin, "id") == "response-healing"
         plugin -> plugin == "response-healing"
       end) do
      [%{"id" => "response-healing"}]
    else
      []
    end
  end

  defp recognized_plugins(_plugins), do: []

  defp response_format(%{} = format) do
    schema = value(format, "json_schema")

    %{
      "type" => safe_identifier(value(format, "type"), 80),
      "json_schema" =>
        if is_map(schema) do
          %{
            "name" => safe_identifier(value(schema, "name"), 120),
            "strict" => boolean(value(schema, "strict"))
          }
          |> compact()
        else
          %{}
        end
    }
    |> compact()
  end

  defp response_format(_format), do: %{}

  defp provider_controls(%{} = provider) do
    %{"require_parameters" => boolean(value(provider, "require_parameters"))}
    |> compact()
  end

  defp provider_controls(_provider), do: %{}

  defp finish_reasons(choices) when is_list(choices) do
    choices
    |> Enum.map(fn
      %{} = choice -> safe_identifier(value(choice, "finish_reason"), 80)
      _choice -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(20)
  end

  defp finish_reasons(_choices), do: []

  defp usage(%{} = usage) do
    Enum.reduce(@usage_keys, %{}, fn key, result ->
      case nonnegative_integer(value(usage, key)) do
        nil -> result
        integer -> Map.put(result, key, integer)
      end
    end)
  end

  defp usage(_usage), do: %{}

  defp compact(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, [], %{}] end)
    |> Map.new()
  end

  defp safe_identifiers(values, max_items, max_chars) when is_list(values) do
    values
    |> Enum.map(&safe_identifier(&1, max_chars))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(max_items)
  end

  defp safe_identifiers(_values, _max_items, _max_chars), do: []

  defp safe_identifier(value, max_chars) when is_binary(value) do
    value = String.trim(value)

    if value != "" and Regex.match?(~r/^[A-Za-z0-9_:.\/-]+$/, value) do
      String.slice(value, 0, max_chars)
    end
  end

  defp safe_identifier(_value, _max_chars), do: nil

  defp value(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} ->
        value

      :error ->
        Enum.find_value(map, fn
          {map_key, value} when is_atom(map_key) ->
            if Atom.to_string(map_key) == key, do: {:found, value}

          _entry ->
            nil
        end)
        |> case do
          {:found, value} -> value
          nil -> nil
        end
    end
  end

  defp boolean(value) when is_boolean(value), do: value
  defp boolean(_value), do: nil

  defp number(value) when is_integer(value) or is_float(value), do: value
  defp number(_value), do: nil

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value), do: nil

  defp list_count(value) when is_list(value), do: length(value)
  defp list_count(_value), do: 0

  defp shape(%{}), do: "map"
  defp shape(value) when is_list(value), do: "list"
  defp shape(value) when is_binary(value), do: "string"
  defp shape(value) when is_number(value), do: "number"
  defp shape(value) when is_boolean(value), do: "boolean"
  defp shape(nil), do: "null"
  defp shape(_value), do: "other"

  defp maybe_mark_oversized(payload, true), do: Map.put(payload, "_audit_truncated", true)
  defp maybe_mark_oversized(payload, false), do: payload

  defp encode(payload) do
    case Jason.encode(payload) do
      {:ok, encoded} -> encoded
      {:error, _reason} -> inspect(payload, limit: :infinity, printable_limit: :infinity)
    end
  end

  defp sha256(value),
    do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
