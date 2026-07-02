defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator do
  @moduledoc """
  Safe local wrapper for JSON Schema validation.

  This module owns the supported workflow schema subset and normalizes JSV
  errors into bounded issue maps so later validation reports never echo raw
  model output.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition

  @supported_keywords MapSet.new(~w(
    $id
    $schema
    additionalProperties
    const
    description
    enum
    items
    maxItems
    maxLength
    maximum
    minimum
    minItems
    minLength
    properties
    required
    title
    type
  ))

  def validate_schema(%SchemaDefinition{schema: schema}), do: validate_schema(schema)

  def validate_schema(%{} = schema) do
    case unsupported_keyword_issues(schema) do
      [] ->
        case JSV.build(schema, default_meta: SchemaDefinition.dialect()) do
          {:ok, root} -> {:ok, root}
          {:error, _error} -> {:error, [issue("invalid_schema_definition", "#")]}
        end

      issues ->
        {:error, issues}
    end
  end

  def validate_schema(_schema), do: {:error, [issue("invalid_schema_definition", "#")]}

  def validate_json(schema_or_definition, payload) when is_binary(payload) do
    case Jason.decode(payload) do
      {:ok, decoded} -> validate_decoded(schema_or_definition, decoded)
      {:error, _error} -> {:error, [issue("invalid_json", "#")]}
    end
  end

  def validate_json(_schema_or_definition, _payload),
    do: {:error, [issue("invalid_json", "#")]}

  def validate_payload(_schema_or_definition, {:refusal, _metadata}),
    do: {:error, [issue("provider_refusal", "#")]}

  def validate_payload(_schema_or_definition, {:incomplete, _metadata}),
    do: {:error, [issue("incomplete_response", "#")]}

  def validate_payload(schema_or_definition, payload) when is_binary(payload),
    do: validate_json(schema_or_definition, payload)

  def validate_payload(schema_or_definition, payload),
    do: validate_decoded(schema_or_definition, payload)

  def validate_decoded(schema_or_definition, decoded) when is_map(decoded) do
    with {:ok, root} <- validate_schema(schema_from(schema_or_definition)) do
      case JSV.validate(decoded, root) do
        {:ok, value} -> {:ok, value}
        {:error, error} -> {:error, issues_from_jsv(error)}
      end
    end
  end

  def validate_decoded(_schema_or_definition, _decoded),
    do: {:error, [issue("invalid_json_root", "#")]}

  def unsupported_keyword_issues(%{} = schema) do
    schema
    |> unsupported_keywords([])
    |> Enum.map(fn path -> issue("unsupported_schema_keyword", json_pointer(path)) end)
  end

  def issue(code, path, message \\ nil) do
    %{
      code: code,
      path: path,
      message: message || default_message(code)
    }
  end

  defp schema_from(%SchemaDefinition{schema: schema}), do: schema
  defp schema_from(%{} = schema), do: schema
  defp schema_from(_schema), do: %{}

  defp unsupported_keywords(value, path, opts \\ [])

  defp unsupported_keywords(%{} = value, path, opts) do
    cond do
      Keyword.get(opts, :property_map?, false) ->
        Enum.flat_map(value, fn {property_name, property_schema} ->
          unsupported_keywords(property_schema, path ++ [to_string(property_name)])
        end)

      true ->
        Enum.flat_map(value, fn {key, nested_value} ->
          key = to_string(key)
          current_path = path ++ [key]

          cond do
            not MapSet.member?(@supported_keywords, key) ->
              [current_path]

            key == "properties" and is_map(nested_value) ->
              unsupported_keywords(nested_value, current_path, property_map?: true)

            key in ["items", "additionalProperties"] and is_map(nested_value) ->
              unsupported_keywords(nested_value, current_path)

            true ->
              []
          end
        end)
    end
  end

  defp unsupported_keywords(_value, _path, _opts), do: []

  defp issues_from_jsv(error) do
    error
    |> JSV.normalize_error()
    |> Map.get(:details, [])
    |> Enum.flat_map(fn detail ->
      detail
      |> Map.get(:errors, [])
      |> Enum.map(fn error ->
        kind = Map.get(error, :kind)
        path = Map.get(detail, :instanceLocation, "#")

        issue(code_for_kind(kind, detail), path)
      end)
    end)
    |> case do
      [] -> [issue("invalid_shape", "#")]
      issues -> issues
    end
  end

  defp code_for_kind(:required, _detail), do: "missing_required_fields"
  defp code_for_kind(:additionalProperties, _detail), do: "additional_properties"
  defp code_for_kind(:enum, _detail), do: "enum_mismatch"
  defp code_for_kind(:type, _detail), do: "type_mismatch"

  defp code_for_kind(:boolean_schema, %{evaluationPath: "#/additionalProperties"}),
    do: "additional_properties"

  defp code_for_kind(:boolean_schema, _detail), do: "invalid_shape"
  defp code_for_kind(_kind, _detail), do: "invalid_shape"

  defp json_pointer([]), do: "#"

  defp json_pointer(path) do
    "#" <>
      Enum.reduce(path, "", fn part, acc ->
        escaped =
          part
          |> String.replace("~", "~0")
          |> String.replace("/", "~1")

        acc <> "/" <> escaped
      end)
  end

  defp default_message("additional_properties"), do: "Output contains unsupported fields"
  defp default_message("enum_mismatch"), do: "Output value is not allowed by schema"
  defp default_message("incomplete_response"), do: "Provider response was incomplete"
  defp default_message("invalid_json"), do: "Output was not valid JSON"
  defp default_message("invalid_json_root"), do: "Output root is invalid"
  defp default_message("invalid_schema_definition"), do: "Schema definition is invalid"
  defp default_message("invalid_shape"), do: "Output shape does not match schema"
  defp default_message("missing_required_fields"), do: "Output is missing required fields"
  defp default_message("provider_refusal"), do: "Provider refused structured output"
  defp default_message("type_mismatch"), do: "Output value has an invalid type"
  defp default_message("unsupported_schema_keyword"), do: "Schema uses an unsupported keyword"
  defp default_message(_code), do: "Schema validation failed"
end
