defmodule ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilder do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig
  alias ChatbotHubVe.LLM.Request

  def build(%Request{} = request, opts \\ []) do
    with {:ok, model} <- model(request, opts),
         :ok <- validate_model(model),
         {:ok, messages} <- messages(request.messages) do
      {:ok,
       %{
         "model" => model,
         "messages" => messages,
         "max_completion_tokens" => max_completion_tokens(request, opts),
         "stream" => Keyword.get(opts, :stream, false)
       }
       |> maybe_put_reasoning(request, opts)
       |> maybe_put_response_format(request)
       |> maybe_put_tools(opts)
       |> reject_empty()}
    end
  end

  defp model(%Request{} = request, opts) do
    configured_models =
      opts[:models] ||
        RuntimeConfig.config()
        |> Keyword.get(:models, [])

    model =
      cond do
        is_binary(opts[:model]) and opts[:model] != "" ->
          opts[:model]

        is_binary(request.model) and request.model != "" ->
          request.model

        is_list(configured_models) and configured_models != [] ->
          List.first(configured_models)

        true ->
          nil
      end

    if is_binary(model) and model != "" do
      {:ok, model}
    else
      {:error, Error.configuration_error("No Cerebras model configured")}
    end
  end

  defp validate_model(model_id) do
    case ModelCatalog.require_capabilities(model_id, ModelCatalog.strict_runtime_capabilities()) do
      {:ok, _model} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp messages(messages) when is_list(messages) and messages != [] do
    {:ok,
     Enum.map(messages, fn message ->
       %{
         "role" => message.role,
         "content" => message.content
       }
       |> maybe_put("tool_call_id", message.metadata["tool_call_id"])
       |> maybe_put("tool_calls", message.metadata["tool_calls"])
     end)}
  end

  defp messages(_messages), do: {:error, Error.invalid_request("LLM messages are required")}

  defp max_completion_tokens(%Request{} = request, opts) do
    opts[:max_completion_tokens] ||
      request.max_output_tokens ||
      cerebras_config()[:max_completion_tokens] ||
      llm_config()[:max_output_tokens] ||
      500
  end

  defp maybe_put_reasoning(body, request, opts) do
    body
    |> maybe_put("reasoning_effort", reasoning_effort(request, opts))
    |> maybe_put("reasoning_format", reasoning_format(opts))
  end

  defp reasoning_effort(%Request{} = request, opts) do
    case Keyword.fetch(opts, :reasoning) do
      {:ok, false} ->
        nil

      _other ->
        opts[:reasoning_effort] ||
          reasoning_effort_from(opts[:reasoning]) ||
          reasoning_effort_from(request.metadata["reasoning"]) ||
          request.metadata["reasoning_effort"] ||
          cerebras_config()[:reasoning_effort]
    end
  end

  defp reasoning_effort_from(%{effort: effort}) when is_binary(effort), do: effort
  defp reasoning_effort_from(%{"effort" => effort}) when is_binary(effort), do: effort
  defp reasoning_effort_from(_reasoning), do: nil

  defp reasoning_format(opts) do
    case Keyword.fetch(opts, :reasoning_format) do
      {:ok, value} -> value
      :error -> cerebras_config()[:reasoning_format] || "hidden"
    end
  end

  defp maybe_put_tools(body, opts) do
    tools = opts[:tools] || request_tools(opts)

    cond do
      not (is_list(tools) and tools != []) ->
        body

      Map.has_key?(body, "response_format") ->
        body

      true ->
        body
        |> Map.put("tools", tools)
        |> Map.put("tool_choice", opts[:tool_choice] || "auto")
        |> Map.put("parallel_tool_calls", false)
    end
  end

  defp maybe_put_response_format(body, %Request{metadata: %{"response_format" => response_format}})
       when is_map(response_format) do
    Map.put(body, "response_format", cerebras_response_format(response_format))
  end

  defp maybe_put_response_format(body, _request), do: body

  defp cerebras_response_format(response_format) do
    update_in(response_format, ["json_schema", "schema"], &drop_unsupported_schema_keywords/1)
  end

  defp drop_unsupported_schema_keywords(%{} = schema) do
    schema
    |> Map.drop(["maxItems", "maxLength", "minLength"])
    |> Map.new(fn {key, value} -> {key, drop_unsupported_schema_keywords(value)} end)
  end

  defp drop_unsupported_schema_keywords(values) when is_list(values) do
    Enum.map(values, &drop_unsupported_schema_keywords/1)
  end

  defp drop_unsupported_schema_keywords(value), do: value

  defp request_tools(opts) do
    if Keyword.get(opts, :tools_enabled, false) do
      ChatbotHubVe.LLM.Tools.openrouter_tools(opts)
    else
      []
    end
  end

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> is_nil(value) or value == [] or value == %{} end)
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, ""), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp cerebras_config, do: RuntimeConfig.config()
  defp llm_config, do: Application.get_env(:chatbot_hub_ve, :llm, [])
end
