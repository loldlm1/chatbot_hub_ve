defmodule ChatbotHubVe.LLM.ToolLoop do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Tools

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

  defp normalize_rounds(value) when is_integer(value) and value >= 0, do: min(value, 2)
  defp normalize_rounds(_value), do: 1
end
