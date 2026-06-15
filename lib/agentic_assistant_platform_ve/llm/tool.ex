defmodule AgenticAssistantPlatformVe.LLM.Tool do
  @enforce_keys [:name, :description, :parameters]
  defstruct [:name, :description, :parameters, metadata: %{}]

  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t(),
          parameters: map(),
          metadata: map()
        }

  def new(attrs) do
    attrs = Map.new(attrs)

    with name when is_binary(name) and name != "" <- attrs[:name] || attrs["name"],
         description when is_binary(description) and description != "" <-
           attrs[:description] || attrs["description"],
         parameters when is_map(parameters) <- attrs[:parameters] || attrs["parameters"] do
      {:ok,
       %__MODULE__{
         name: name,
         description: description,
         parameters: parameters,
         metadata: normalize_metadata(attrs[:metadata] || attrs["metadata"] || %{})
       }}
    else
      _error -> {:error, :invalid_tool}
    end
  end

  def new!(attrs) do
    case new(attrs) do
      {:ok, tool} -> tool
      {:error, reason} -> raise ArgumentError, "invalid LLM tool: #{inspect(reason)}"
    end
  end

  def to_openrouter(%__MODULE__{} = tool) do
    %{
      "type" => "function",
      "function" => %{
        "name" => tool.name,
        "description" => tool.description,
        "parameters" => tool.parameters
      }
    }
  end

  defp normalize_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_metadata(_metadata), do: %{}
end
