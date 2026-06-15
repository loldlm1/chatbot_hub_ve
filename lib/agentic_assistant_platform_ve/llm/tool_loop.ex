defmodule AgenticAssistantPlatformVe.LLM.ToolLoop do
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Tools

  def enabled?(opts \\ []), do: Keyword.get(opts, :tools_enabled, false)

  def max_rounds(opts \\ []) do
    opts
    |> Keyword.get(:max_tool_rounds, 1)
    |> normalize_rounds()
  end

  def validate_tool_call(%{"function" => %{"name" => name}}) when is_binary(name) do
    if Tools.allowed_name?(name) do
      :ok
    else
      {:error, Error.invalid_request("Unknown tool")}
    end
  end

  def validate_tool_call(_tool_call), do: {:error, Error.invalid_request("Invalid tool call")}

  def normalize_tool_call(%{"id" => id, "function" => %{"name" => name} = function} = call)
      when is_binary(id) and is_binary(name) do
    with :ok <- validate_tool_call(call),
         {:ok, arguments} <- decode_arguments(function["arguments"]) do
      {:ok, %{id: id, name: name, arguments: arguments}}
    end
  end

  def normalize_tool_call(_tool_call),
    do: {:error, Error.invalid_request("Invalid tool call")}

  defp decode_arguments(arguments) when is_map(arguments), do: {:ok, arguments}

  defp decode_arguments(arguments) when is_binary(arguments) do
    with true <- byte_size(arguments) <= 8_000,
         {:ok, decoded} <- Jason.decode(arguments),
         true <- is_map(decoded) do
      {:ok, decoded}
    else
      false -> {:error, Error.invalid_request("Tool arguments are too large")}
      _error -> {:error, Error.invalid_request("Invalid tool arguments")}
    end
  end

  defp decode_arguments(_arguments),
    do: {:error, Error.invalid_request("Invalid tool arguments")}

  defp normalize_rounds(value) when is_integer(value) and value >= 0, do: min(value, 2)
  defp normalize_rounds(_value), do: 1
end
