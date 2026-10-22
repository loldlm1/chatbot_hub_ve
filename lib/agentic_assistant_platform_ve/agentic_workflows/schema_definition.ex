defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition do
  @moduledoc """
  Normalized workflow-owned or app-managed JSON schema definition.

  The definition stores safe contract metadata only. Prompt bodies, messages,
  provider payloads, tool payloads, credentials, tokens, and hidden reasoning
  do not belong here.
  """

  @dialect "https://json-schema.org/draft/2020-12/schema"

  @enforce_keys [:name, :version, :source, :source_ref, :dialect, :strict, :schema, :hash]
  defstruct [
    :name,
    :version,
    :source,
    :source_ref,
    :dialect,
    :strict,
    :schema,
    :hash,
    routeable_fields: [],
    audit_projection: nil
  ]

  def dialect, do: @dialect

  def from_response_format(response_format, opts \\ [])

  def from_response_format(response_format, opts) when is_map(response_format) do
    with %{} = envelope <- get_value(response_format, "json_schema"),
         "json_schema" <- get_value(response_format, "type"),
         name when is_binary(name) and name != "" <- get_value(envelope, "name"),
         strict when is_boolean(strict) <- get_value(envelope, "strict"),
         %{} = schema <- get_value(envelope, "schema") do
      {:ok,
       %__MODULE__{
         name: name,
         version: string_option(opts, :version, "current"),
         source: string_option(opts, :source, "app_managed"),
         source_ref: string_option(opts, :source_ref, "unknown"),
         dialect: string_option(opts, :dialect, @dialect),
         strict: strict,
         schema: schema,
         hash: hash_schema(schema),
         routeable_fields: string_list_option(opts, :routeable_fields),
         audit_projection: string_or_nil(Keyword.get(opts, :audit_projection))
       }}
    else
      _invalid -> {:error, :invalid_response_format}
    end
  end

  def from_response_format(_response_format, _opts), do: {:error, :invalid_response_format}

  def from_schema(attrs) when is_map(attrs) do
    with name when is_binary(name) and name != "" <- get_value(attrs, "name"),
         version when is_binary(version) and version != "" <- get_value(attrs, "version"),
         source when source in ["app_managed", "workflow_owned"] <- get_value(attrs, "source"),
         source_ref when is_binary(source_ref) and source_ref != "" <-
           get_value(attrs, "source_ref"),
         dialect when is_binary(dialect) and dialect != "" <- get_value(attrs, "dialect"),
         strict when is_boolean(strict) <- get_value(attrs, "strict"),
         %{} = schema <- get_value(attrs, "schema") do
      computed_hash = hash_schema(schema)
      provided_hash = get_value(attrs, "hash")

      if hash_compatible?(provided_hash, computed_hash) do
        {:ok,
         %__MODULE__{
           name: name,
           version: version,
           source: source,
           source_ref: source_ref,
           dialect: dialect,
           strict: strict,
           schema: schema,
           hash: computed_hash,
           routeable_fields: string_list(get_value(attrs, "routeable_fields")),
           audit_projection: string_or_nil(get_value(attrs, "audit_projection"))
         }}
      else
        {:error, :schema_hash_mismatch}
      end
    else
      _invalid -> {:error, :invalid_schema_definition}
    end
  end

  def from_schema(_attrs), do: {:error, :invalid_schema_definition}

  def hash_schema(schema) do
    schema
    |> canonical_json()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  def placeholder_hash?(value) when is_binary(value) do
    normalized = String.downcase(String.trim(value))

    normalized == "" or
      String.starts_with?(normalized, "placeholder") or
      String.contains?(normalized, "placeholder-until")
  end

  def placeholder_hash?(_value), do: false

  def canonical_json(value) do
    value
    |> canonical_encode()
    |> IO.iodata_to_binary()
  end

  def to_ref(%__MODULE__{} = definition) do
    %{
      "name" => definition.name,
      "version" => definition.version,
      "source" => definition.source_ref,
      "hash" => definition.hash
    }
  end

  defp canonical_encode(%{} = value) do
    entries =
      value
      |> Enum.map(fn {key, nested_value} -> {to_string(key), nested_value} end)
      |> Enum.sort_by(fn {key, _value} -> key end)
      |> Enum.map(fn {key, nested_value} ->
        [Jason.encode!(key), ?:, canonical_encode(nested_value)]
      end)
      |> Enum.intersperse(?,)

    [?{, entries, ?}]
  end

  defp canonical_encode(value) when is_list(value) do
    [?[, value |> Enum.map(&canonical_encode/1) |> Enum.intersperse(?,), ?]]
  end

  defp canonical_encode(value) when is_binary(value), do: Jason.encode!(value)
  defp canonical_encode(value) when is_integer(value), do: Integer.to_string(value)
  defp canonical_encode(value) when is_float(value), do: Jason.encode!(value)
  defp canonical_encode(value) when is_boolean(value), do: Atom.to_string(value)
  defp canonical_encode(nil), do: "null"

  # Every caller supplies a literal schema field name, never an input key.
  # sobelow_skip ["DOS.StringToAtom"]
  defp get_value(map, key) do
    Map.get(map, key) || Map.get(map, String.to_atom(key))
  end

  defp string_option(opts, key, default) do
    opts
    |> Keyword.get(key, default)
    |> string_or_nil()
    |> case do
      nil -> default
      value -> value
    end
  end

  defp string_list_option(opts, key) do
    opts
    |> Keyword.get(key, [])
    |> string_list()
  end

  defp string_list(value) do
    value
    |> List.wrap()
    |> Enum.flat_map(fn
      value when is_binary(value) and value != "" -> [value]
      _value -> []
    end)
  end

  defp string_or_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp string_or_nil(_value), do: nil

  defp hash_compatible?(nil, _computed_hash), do: true
  defp hash_compatible?(hash, _computed_hash) when hash in ["", "placeholder"], do: true
  defp hash_compatible?(hash, computed_hash) when is_binary(hash), do: hash == computed_hash
  defp hash_compatible?(_hash, _computed_hash), do: false
end
