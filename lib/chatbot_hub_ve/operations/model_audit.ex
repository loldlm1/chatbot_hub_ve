defmodule ChatbotHubVe.Operations.ModelAudit do
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.Tenants.Scope

  @default_base_url "https://openrouter.ai/api/v1"

  def audit(model_id, opts \\ [])

  def audit(model_id, opts) when is_binary(model_id) do
    with {:ok, model} <- fetch_model(model_id, opts),
         {:ok, endpoints} <- fetch_endpoints(model_id, opts) do
      required = Enum.map(ModelCatalog.strict_runtime_capabilities(), &Atom.to_string/1)
      model_params = normalize_parameters(model["supported_parameters"])

      endpoint_summaries =
        Enum.map(endpoints, fn endpoint ->
          params = normalize_parameters(endpoint["supported_parameters"])

          %{
            provider_name: safe_text(endpoint["provider_name"]),
            missing_parameters: missing(required, params),
            supports_required_parameters: missing(required, params) == []
          }
        end)

      {:ok,
       %{
         model: model_id,
         catalog_status: ModelCatalog.route_status(model_id),
         route_type: route_type(model_id),
         required_parameters: required,
         model_missing_parameters: missing(required, model_params),
         model_supports_required_parameters: missing(required, model_params) == [],
         endpoint_count: length(endpoint_summaries),
         compatible_endpoint_count:
           Enum.count(endpoint_summaries, & &1.supports_required_parameters),
         endpoints: endpoint_summaries,
         live_probe_required: true
       }}
    end
  end

  def audit(_model_id, _opts), do: {:error, :invalid_model_id}

  def strict_probe(model_id, opts \\ [])

  def strict_probe(model_id, _opts) when is_binary(model_id) do
    request =
      Request.new!(probe_scope(), %{
        session_public_id: "chat_sess_model_audit",
        model: model_id,
        messages: [
          Message.new!(:system, "Responde en espanol claro."),
          Message.new!(:user, "Responde con un saludo corto.")
        ],
        max_output_tokens: 120,
        metadata: %{
          "reasoning" => %{effort: "low", exclude: true},
          "response_format" => RecommendationPresentation.response_format()
        }
      })

    llm_opts = [
      provider: :openrouter,
      model: model_id,
      models: [model_id],
      tools_enabled: true,
      tool_choice: "none",
      provider_policy: strict_provider_policy(model_id)
    ]

    case LLM.complete(request, llm_opts) do
      {:ok, response} ->
        case RecommendationPresentation.normalize_response(response, nil) do
          {:ok, _normalized_response, _presentation} ->
            %{
              model: model_id,
              status: "passed",
              provider: response.provider,
              selected_model: response.model,
              input_tokens: response.usage.input_tokens,
              output_tokens: response.usage.output_tokens,
              failure_class: nil,
              error_type: nil
            }

          {:error, %Error{} = error} ->
            failed_probe(model_id, error)
        end

      {:error, %Error{} = error} ->
        failed_probe(model_id, error)
    end
  end

  def strict_probe(_model_id, _opts), do: {:error, :invalid_model_id}

  defp fetch_model(model_id, opts) do
    with {:ok, body} <- get_json("/models", opts),
         %{} = model <- Enum.find(body["data"] || [], &(&1["id"] == model_id)) do
      {:ok, model}
    else
      nil -> {:error, :model_not_found}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_model_payload}
    end
  end

  defp fetch_endpoints(model_id, opts) do
    with {:ok, body} <- get_json("/models/#{encoded_model_path(model_id)}/endpoints", opts),
         endpoints when is_list(endpoints) <- get_in(body, ["data", "endpoints"]) do
      {:ok, endpoints}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_endpoint_payload}
    end
  end

  defp get_json(path, opts) do
    base_url = Keyword.get(opts, :base_url, @default_base_url)

    case Req.get(base_url <> path, http_errors: :return, receive_timeout: 15_000) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 and is_map(body) ->
        {:ok, body}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :not_found}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_error, status}}

      {:error, reason} ->
        {:error, {:transport_error, inspect(reason)}}
    end
  end

  defp strict_provider_policy(model_id) do
    base = %{
      allow_fallbacks: true,
      require_parameters: true,
      data_collection: "deny",
      sort: "throughput"
    }

    case route_type(model_id) do
      :free -> Map.put(base, :max_price, %{prompt: 0.0, completion: 0.0})
      _other -> maybe_put_openrouter_throughput(base, model_id)
    end
  end

  defp maybe_put_openrouter_throughput(policy, "openai/gpt-oss-120b"),
    do: Map.put(policy, :preferred_min_throughput, %{p90: 50})

  defp maybe_put_openrouter_throughput(policy, _model_id), do: policy

  defp probe_scope do
    %Scope{
      tenant_id: 0,
      tenant_public_id: "ten_model_audit",
      status: "active",
      tier: "internal"
    }
  end

  defp route_type(model_id) do
    case ModelCatalog.fetch(model_id) do
      {:ok, model} -> model.route_type
      {:error, _error} -> :unknown
    end
  end

  defp normalize_parameters(parameters) when is_list(parameters) do
    parameters
    |> Enum.filter(&is_binary/1)
    |> MapSet.new()
  end

  defp normalize_parameters(_parameters), do: MapSet.new()

  defp missing(required, supported) do
    Enum.reject(required, &MapSet.member?(supported, &1))
  end

  defp encoded_model_path(model_id) do
    model_id
    |> String.split("/")
    |> Enum.map_join("/", fn segment -> URI.encode(segment, &URI.char_unreserved?/1) end)
  end

  defp safe_text(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_text(_value), do: "unknown"

  defp failed_probe(model_id, %Error{} = error) do
    %{
      model: model_id,
      status: "failed",
      provider: "openrouter",
      selected_model: model_id,
      input_tokens: 0,
      output_tokens: 0,
      failure_class: error.metadata["failure_class"] || error.metadata["contract_failure"],
      error_type: Atom.to_string(error.type)
    }
  end
end
