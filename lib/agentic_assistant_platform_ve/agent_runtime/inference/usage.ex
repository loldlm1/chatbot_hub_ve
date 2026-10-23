defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage do
  @moduledoc "Usage telemetry DTO. Its estimates and defaults never settle provider financial liabilities."
  @enforce_keys []
  defstruct input_tokens: 0,
            output_tokens: 0,
            estimated_cost_micros: 0,
            provider_actual_cost_micros: 0,
            metadata: %{}

  @type t :: %__MODULE__{
          input_tokens: non_neg_integer(),
          output_tokens: non_neg_integer(),
          estimated_cost_micros: non_neg_integer(),
          provider_actual_cost_micros: non_neg_integer(),
          metadata: map()
        }

  def new(attrs \\ %{}) do
    attrs = Map.new(attrs)

    %__MODULE__{
      input_tokens: nonnegative_integer(attrs[:input_tokens] || attrs["input_tokens"]),
      output_tokens: nonnegative_integer(attrs[:output_tokens] || attrs["output_tokens"]),
      estimated_cost_micros:
        nonnegative_integer(attrs[:estimated_cost_micros] || attrs["estimated_cost_micros"]),
      provider_actual_cost_micros:
        nonnegative_integer(
          attrs[:provider_actual_cost_micros] || attrs["provider_actual_cost_micros"]
        ),
      metadata: metadata(attrs[:metadata] || attrs["metadata"] || %{})
    }
  end

  def estimate(messages, content) do
    input_characters =
      messages
      |> List.wrap()
      |> Enum.map(& &1.content)
      |> Enum.join(" ")
      |> String.length()

    output_characters = content |> to_string() |> String.length()

    new(%{
      input_tokens: estimate_tokens(input_characters),
      output_tokens: estimate_tokens(output_characters),
      estimated_cost_micros: 0,
      metadata: %{"estimated" => true}
    })
  end

  defp estimate_tokens(characters), do: max(div(characters + 3, 4), 1)

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value), do: 0

  defp metadata(value) when is_map(value),
    do: Map.new(value, fn {key, val} -> {to_string(key), val} end)

  defp metadata(_value), do: %{}
end
