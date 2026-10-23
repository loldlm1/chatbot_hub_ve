defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalog do
  @moduledoc "Exact account model/capability selection without successor substitution."

  @doc "Selects an explicitly supported model, tool capability and reasoning level."
  def select(models, model_id, reasoning) when is_list(models) and is_binary(model_id) do
    case Enum.find(models, &(&1["slug"] == model_id)) do
      nil -> {:error, :unsupported_model}
      model -> select_capabilities(model, model_id, reasoning)
    end
  end

  def select(_, _, _), do: {:error, :unsupported_model}

  defp select_capabilities(model, model_id, reasoning) do
    cond do
      model["supports_tools"] != true ->
        {:error, :unsupported_tools}

      reasoning not in List.wrap(model["reasoning_efforts"]) ->
        {:error, :unsupported_reasoning}

      not is_integer(model["context_window"]) or model["context_window"] < 1 ->
        {:error, :unknown_context_capacity}

      true ->
        {:ok, %{model: model_id, reasoning: reasoning, context_window: model["context_window"]}}
    end
  end
end
