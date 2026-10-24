defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalog do
  @moduledoc "Typed account capabilities and exact selections supported by the native transport."
  @efforts ~w(low medium high xhigh max)

  @doc "Normalizes bounded model metadata without retaining provider instructions or credentials."
  def normalize(models) when is_list(models) and length(models) <= 2048 do
    if Enum.all?(models, &(is_map(&1) and identifier?(&1["slug"]))) do
      safe = Enum.map(models, &normalize_model/1)
      if byte_size(Jason.encode!(safe)) <= 1_048_576, do: {:ok, safe}, else: invalid()
    else
      invalid()
    end
  rescue
    _ -> invalid()
  end

  def normalize(_), do: invalid()

  @doc "Projects only displayable, normalized account choices, in provider order."
  def visible(models) do
    case normalize(models) do
      {:ok, safe} -> Enum.filter(safe, &(&1["visibility"] == "list"))
      _ -> []
    end
  end

  @doc "Selects an explicitly supported model, tool capability and reasoning level."
  def select(models, model_id, reasoning) when is_binary(model_id) do
    case Enum.find(visible(models), &(&1["slug"] == model_id)) do
      nil -> {:error, :unsupported_model}
      model -> select_capabilities(model, model_id, reasoning)
    end
  end

  def select(_, _, _), do: {:error, :unsupported_model}

  defp normalize_model(model) do
    %{
      "slug" => model["slug"],
      "display_name" => label(model["display_name"], model["slug"]),
      "visibility" => visibility(model),
      "supports_tools" => tools?(model),
      "reasoning_efforts" => efforts(model),
      "context_window" => capacity(model["context_window"])
    }
  end

  defp tools?(model) do
    case Map.fetch(model, "supports_tools") do
      {:ok, value} -> value == true
      :error -> model["supports_parallel_tool_calls"] == true
    end
  end

  defp efforts(model) do
    values =
      case Map.fetch(model, "reasoning_efforts") do
        {:ok, values} when is_list(values) -> values
        :error -> native_efforts(model["supported_reasoning_levels"])
        _ -> []
      end

    values |> Enum.filter(&(&1 in @efforts)) |> Enum.uniq()
  end

  defp native_efforts(levels) when is_list(levels),
    do: Enum.flat_map(levels, fn level -> if is_map(level), do: [level["effort"]], else: [] end)

  defp native_efforts(_), do: []
  defp capacity(value) when is_integer(value) and value > 0, do: value
  defp capacity(_), do: nil
  defp visibility(%{"visibility" => "list"}), do: "list"
  defp visibility(model) when not is_map_key(model, "visibility"), do: "list"
  defp visibility(_), do: "hide"

  defp label(value, fallback) when is_binary(value) and byte_size(value) in 1..256 do
    if String.valid?(value) and not Regex.match?(~r/[\x00-\x1F\x7F]/u, value),
      do: value,
      else: fallback
  end

  defp label(_, fallback), do: fallback

  defp identifier?(value) when is_binary(value) and byte_size(value) in 1..256,
    do: String.valid?(value) and not Regex.match?(~r/[\x00-\x20\x7F]/u, value)

  defp identifier?(_), do: false
  defp invalid, do: {:error, :invalid_model_catalog}

  defp select_capabilities(model, model_id, reasoning) do
    cond do
      model["supports_tools"] != true ->
        {:error, :unsupported_tools}

      reasoning not in model["reasoning_efforts"] ->
        {:error, :unsupported_reasoning}

      not is_integer(model["context_window"]) or model["context_window"] < 1 ->
        {:error, :unknown_context_capacity}

      true ->
        {:ok, %{model: model_id, reasoning: reasoning, context_window: model["context_window"]}}
    end
  end
end
