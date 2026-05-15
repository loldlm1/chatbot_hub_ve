defmodule ChatbotHubVe.LLM.ModelCatalog do
  alias ChatbotHubVe.LLM.Error

  @capabilities %{
    reasoning: true,
    tools: true,
    tool_choice: true,
    structured_outputs: true
  }

  @models %{
    "openai/gpt-oss-120b" => %{
      id: "openai/gpt-oss-120b",
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @capabilities
    },
    "openai/gpt-oss-20b" => %{
      id: "openai/gpt-oss-20b",
      prompt_micros_per_million: 30_000,
      completion_micros_per_million: 140_000,
      context_length: 131_072,
      max_completion_tokens: 131_072,
      capabilities: @capabilities
    },
    "openai/gpt-oss-120b:free" => %{
      id: "openai/gpt-oss-120b:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @capabilities
    },
    "openai/gpt-oss-20b:free" => %{
      id: "openai/gpt-oss-20b:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 131_072,
      max_completion_tokens: 8_192,
      capabilities: @capabilities
    },
    "nvidia/nemotron-nano-9b-v2:free" => %{
      id: "nvidia/nemotron-nano-9b-v2:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 32_000,
      max_completion_tokens: nil,
      capabilities: @capabilities
    },
    "google/gemma-4-26b-a4b-it" => %{
      id: "google/gemma-4-26b-a4b-it",
      prompt_micros_per_million: 60_000,
      completion_micros_per_million: 330_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @capabilities
    },
    "google/gemma-4-26b-a4b-it:free" => %{
      id: "google/gemma-4-26b-a4b-it:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 262_144,
      max_completion_tokens: 32_768,
      capabilities: @capabilities
    },
    "google/gemma-4-31b-it" => %{
      id: "google/gemma-4-31b-it",
      prompt_micros_per_million: 130_000,
      completion_micros_per_million: 380_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @capabilities
    }
  }

  def all, do: @models

  def allowed_ids do
    @models
    |> Map.keys()
    |> Enum.sort()
  end

  def fetch(model_id) when is_binary(model_id) do
    case Map.fetch(@models, model_id) do
      {:ok, model} ->
        {:ok, model}

      :error ->
        {:error,
         Error.configuration_error("LLM model is not allowed", %{
           model: sanitize_model_id(model_id)
         })}
    end
  end

  def fetch(_model_id), do: {:error, Error.configuration_error("LLM model is not configured")}

  def allowed?(model_id) when is_binary(model_id), do: Map.has_key?(@models, model_id)
  def allowed?(_model_id), do: false

  def require_capabilities(model_id, capabilities) when is_list(capabilities) do
    with {:ok, model} <- fetch(model_id) do
      missing =
        Enum.reject(capabilities, fn capability ->
          get_in(model, [:capabilities, capability]) == true
        end)

      if missing == [] do
        {:ok, model}
      else
        {:error,
         Error.configuration_error("LLM model does not support required capabilities", %{
           model: model_id,
           missing_capabilities: Enum.map(missing, &Atom.to_string/1)
         })}
      end
    end
  end

  defp sanitize_model_id(model_id) do
    model_id
    |> to_string()
    |> String.slice(0, 160)
  end
end
