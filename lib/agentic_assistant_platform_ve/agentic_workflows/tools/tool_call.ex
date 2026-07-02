defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolCall do
  @moduledoc """
  Transient normalized tool call shape for workflow authorization.

  Raw decoded arguments are kept only in memory long enough for schema
  validation. Safe projections never include argument values.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator

  @enforce_keys [:name, :arguments, :argument_hash, :argument_field_names]
  defstruct [:name, :arguments, :argument_hash, :argument_field_names]

  def normalize_many(calls) when is_list(calls) do
    calls
    |> Enum.with_index()
    |> Enum.reduce({[], []}, fn {call, index}, {calls, issues} ->
      case normalize(call, path: "#/tool_calls/#{index}") do
        {:ok, %__MODULE__{} = tool_call} -> {[tool_call | calls], issues}
        {:error, issue} -> {calls, issues ++ [issue]}
      end
    end)
    |> then(fn {calls, issues} -> {Enum.reverse(calls), issues} end)
  end

  def normalize_many(_calls), do: {[], [issue("unauthorized_tool_call", "#/tool_calls")]}

  def normalize(attrs, opts \\ [])

  def normalize(%{} = attrs, opts) do
    path = Keyword.get(opts, :path, "#/tool_calls")
    attrs = stringify_keys(attrs)

    with {:ok, name} <- tool_name(attrs),
         {:ok, arguments} <- arguments(attrs, path) do
      {:ok,
       %__MODULE__{
         name: name,
         arguments: arguments,
         argument_hash: SchemaDefinition.hash_schema(arguments),
         argument_field_names: field_names(arguments)
       }}
    else
      {:error, %{} = issue} -> {:error, issue}
      {:error, code} -> {:error, issue(code, path)}
    end
  end

  def normalize(_attrs, opts) do
    path = Keyword.get(opts, :path, "#/tool_calls")
    {:error, issue("unauthorized_tool_call", path)}
  end

  def safe_projection(%__MODULE__{} = call) do
    %{
      "tool_name" => call.name,
      "argument_hash" => call.argument_hash,
      "argument_field_names" => call.argument_field_names
    }
  end

  defp tool_name(%{"function" => %{} = function} = attrs) do
    name =
      first_present([
        attrs["name"],
        function["name"],
        attrs["tool"]
      ])

    string_name(name)
  end

  defp tool_name(attrs) do
    name =
      first_present([
        attrs["tool"],
        attrs["name"],
        function_name(attrs["function"])
      ])

    string_name(name)
  end

  defp string_name(name) when is_binary(name) do
    name = String.trim(name)
    if name == "", do: {:error, :unauthorized_tool_call}, else: {:ok, name}
  end

  defp string_name(_name), do: {:error, :unauthorized_tool_call}

  defp function_name(%{} = function), do: function["name"]
  defp function_name(_function), do: nil

  defp arguments(%{"function" => %{} = function} = attrs, path) do
    attrs
    |> Map.get("arguments", Map.get(function, "arguments", %{}))
    |> decode_arguments("#{path}/arguments")
  end

  defp arguments(attrs, path) do
    attrs
    |> Map.get("arguments", Map.get(attrs, "args", %{}))
    |> decode_arguments("#{path}/arguments")
  end

  defp decode_arguments(%{} = arguments, _path), do: {:ok, stringify_keys(arguments)}

  defp decode_arguments(arguments, path) when is_binary(arguments) do
    case Jason.decode(arguments) do
      {:ok, %{} = decoded} -> {:ok, stringify_keys(decoded)}
      {:ok, _decoded} -> {:error, issue("invalid_json_root", path)}
      {:error, _error} -> {:error, issue("invalid_json", path)}
    end
  end

  defp decode_arguments(_arguments, path), do: {:error, issue("invalid_json_root", path)}

  defp issue(code, path), do: SchemaValidator.issue(to_string(code), path)

  defp stringify_keys(map) do
    Map.new(map, fn {key, value} ->
      value =
        cond do
          is_map(value) -> stringify_keys(value)
          is_list(value) -> Enum.map(value, &stringify_nested/1)
          true -> value
        end

      {to_string(key), value}
    end)
  end

  defp stringify_nested(value) when is_map(value), do: stringify_keys(value)
  defp stringify_nested(value) when is_list(value), do: Enum.map(value, &stringify_nested/1)
  defp stringify_nested(value), do: value

  defp field_names(arguments) do
    arguments
    |> Map.keys()
    |> Enum.map(&to_string/1)
    |> Enum.sort()
    |> Enum.take(20)
  end

  defp first_present(values) do
    Enum.find(values, fn
      nil -> false
      "" -> false
      _value -> true
    end)
  end
end
