defmodule ChatbotHubVe.LLM.ModelCatalog do
  alias ChatbotHubVe.LLM.Error

  @strict_runtime_capabilities [
    :reasoning,
    :tools,
    :tool_choice,
    :structured_outputs,
    :response_format
  ]

  @strict_capabilities %{
    reasoning: true,
    tools: true,
    tool_choice: true,
    structured_outputs: true,
    response_format: true
  }

  @compatibility_capabilities %{
    reasoning: true,
    tools: true,
    tool_choice: true,
    structured_outputs: false,
    response_format: false
  }

  @gemma_free_capabilities %{
    reasoning: true,
    tools: true,
    tool_choice: true,
    structured_outputs: false,
    response_format: true
  }

  @models %{
    "openai/gpt-5.4-nano" => %{
      id: "openai/gpt-5.4-nano",
      prompt_micros_per_million: 200_000,
      completion_micros_per_million: 1_250_000,
      context_length: 400_000,
      max_completion_tokens: 128_000,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "openai/gpt-oss-120b" => %{
      id: "openai/gpt-oss-120b",
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "deepseek/deepseek-v4-flash" => %{
      id: "deepseek/deepseek-v4-flash",
      prompt_micros_per_million: 100_000,
      completion_micros_per_million: 200_000,
      context_length: 1_048_576,
      max_completion_tokens: 16_384,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "minimax/minimax-m2.7" => %{
      id: "minimax/minimax-m2.7",
      prompt_micros_per_million: 260_000,
      completion_micros_per_million: 1_200_000,
      context_length: 204_800,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "google/gemini-3.1-flash-lite" => %{
      id: "google/gemini-3.1-flash-lite",
      prompt_micros_per_million: 250_000,
      completion_micros_per_million: 1_500_000,
      context_length: 1_048_576,
      max_completion_tokens: 65_536,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "gpt-oss-120b" => %{
      id: "gpt-oss-120b",
      prompt_micros_per_million: 250_000,
      completion_micros_per_million: 690_000,
      context_length: 131_072,
      max_completion_tokens: 40_960,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :cerebras_free
    },
    "openai/gpt-oss-20b" => %{
      id: "openai/gpt-oss-20b",
      prompt_micros_per_million: 30_000,
      completion_micros_per_million: 140_000,
      context_length: 131_072,
      max_completion_tokens: 131_072,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "openai/gpt-oss-120b:free" => %{
      id: "openai/gpt-oss-120b:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @compatibility_capabilities,
      route_status: :compatibility_only,
      route_type: :free
    },
    "openai/gpt-oss-20b:free" => %{
      id: "openai/gpt-oss-20b:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 131_072,
      max_completion_tokens: 8_192,
      capabilities: @compatibility_capabilities,
      route_status: :compatibility_only,
      route_type: :free
    },
    "nvidia/nemotron-nano-9b-v2:free" => %{
      id: "nvidia/nemotron-nano-9b-v2:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 32_000,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_rejected,
      route_type: :free
    },
    "nvidia/nemotron-3-super-120b-a12b:free" => %{
      id: "nvidia/nemotron-3-super-120b-a12b:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 1_000_000,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_rejected,
      route_type: :free
    },
    "google/gemma-4-26b-a4b-it" => %{
      id: "google/gemma-4-26b-a4b-it",
      prompt_micros_per_million: 60_000,
      completion_micros_per_million: 330_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    },
    "google/gemma-4-26b-a4b-it:free" => %{
      id: "google/gemma-4-26b-a4b-it:free",
      prompt_micros_per_million: 0,
      completion_micros_per_million: 0,
      context_length: 262_144,
      max_completion_tokens: 32_768,
      capabilities: @gemma_free_capabilities,
      route_status: :compatibility_only,
      route_type: :free
    },
    "google/gemma-4-31b-it" => %{
      id: "google/gemma-4-31b-it",
      prompt_micros_per_million: 130_000,
      completion_micros_per_million: 380_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      capabilities: @strict_capabilities,
      route_status: :strict_approved,
      route_type: :paid
    }
  }

  def all, do: @models
  def strict_runtime_capabilities, do: @strict_runtime_capabilities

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

  def strict_approved?(model_id) when is_binary(model_id) do
    case Map.fetch(@models, model_id) do
      {:ok, %{route_status: :strict_approved}} -> true
      _other -> false
    end
  end

  def strict_approved?(_model_id), do: false

  def strict_approved_ids do
    @models
    |> Enum.filter(fn {_id, model} -> model.route_status == :strict_approved end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  def strict_openrouter_model_ids do
    @models
    |> Enum.filter(fn {_id, model} ->
      model.route_status == :strict_approved and model.route_type == :paid
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  def strict_openrouter_model_options do
    strict_openrouter_model_ids()
    |> Enum.map(&{model_label(&1), &1})
  end

  def route_status(model_id) when is_binary(model_id) do
    case Map.fetch(@models, model_id) do
      {:ok, model} -> model.route_status
      :error -> :unknown
    end
  end

  def route_status(_model_id), do: :unknown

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

  defp model_label("openai/gpt-5.4-nano"), do: "OpenAI GPT 5.4 Nano"
  defp model_label("openai/gpt-oss-120b"), do: "OpenAI GPT OSS 120B"
  defp model_label("openai/gpt-oss-20b"), do: "OpenAI GPT OSS 20B"
  defp model_label("deepseek/deepseek-v4-flash"), do: "DeepSeek V4 Flash"
  defp model_label("minimax/minimax-m2.7"), do: "MiniMax M2.7"
  defp model_label("google/gemini-3.1-flash-lite"), do: "Google Gemini 3.1 Flash Lite"
  defp model_label("google/gemma-4-26b-a4b-it"), do: "Google Gemma 4 26B A4B"
  defp model_label("google/gemma-4-31b-it"), do: "Google Gemma 4 31B"
  defp model_label(model_id), do: model_id
end
