defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClient do
  @moduledoc "Single-dispatch ReqLLM transport with a final endpoint and canonical-body guard."
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ChatModel

  @doc false
  def descriptor(%{provider: :openai, model: id}) do
    %{
      provider: :openai,
      id: id,
      provider_model_id: id,
      extra: %{wire: %{protocol: "openai_responses"}}
    }
  end

  def descriptor(%{provider: provider, model: id}),
    do: %{provider: provider, id: id, provider_model_id: id}

  @doc "Starts one HTTP stream; the consumer owns its close callback."
  def stream(model, context, opts) do
    case ReqLLM.stream_text(descriptor(model), context, options(model, opts)) do
      {:ok, response} ->
        {:ok, ReqLLM.StreamResponse.events(response),
         fn -> ReqLLM.StreamResponse.close(response) end}

      {:error, _reason} ->
        {:error, :provider_unavailable}
    end
  rescue
    _exception -> {:error, :provider_unavailable}
  end

  @doc false
  def options(model, opts) do
    opts
    |> provider_options(model)
    |> normalize_reasoning()
    |> Keyword.drop([:exact_body, :test_owner, :test_events, :trace?, :retry])
    |> Keyword.update(:tools, [], &Enum.map(&1, fn tool -> serialize_tool(tool) end))
    |> Keyword.put(:max_retries, 0)
    |> Keyword.put(:req_http_options, retry: false, redirect: false)
    |> Keyword.put(:on_finch_request, &guard_request(model, &1, opts))
  end

  defp normalize_reasoning(opts) do
    case Keyword.fetch(opts, :reasoning_effort) do
      {:ok, value} -> Keyword.put(opts, :reasoning_effort, reasoning_effort(value))
      :error -> opts
    end
  end

  defp reasoning_effort("none"), do: :none
  defp reasoning_effort("minimal"), do: :minimal
  defp reasoning_effort("low"), do: :low
  defp reasoning_effort("medium"), do: :medium
  defp reasoning_effort("high"), do: :high
  defp reasoning_effort("xhigh"), do: :xhigh
  defp reasoning_effort("max"), do: :max
  defp reasoning_effort("default"), do: :default
  defp reasoning_effort(other), do: other

  defp provider_options(opts, %{provider: :openrouter}) do
    Keyword.put(opts, :provider_options,
      openrouter_provider: %{
        allow_fallbacks: false,
        require_parameters: true,
        data_collection: "deny"
      }
    )
  end

  defp provider_options(opts, _), do: opts

  @doc false
  def guard_request(model, request, opts) do
    expected =
      case model.provider do
        :openai -> {"api.openai.com", "/v1/responses"}
        :openrouter -> {"openrouter.ai", "/api/v1/chat/completions"}
      end

    unless request.scheme == :https and request.port == 443 and
             {request.host, request.path} == expected and request.query in [nil, ""] and
             request.method == "POST" do
      raise ArgumentError, "provider request rejected"
    end

    body =
      case Keyword.fetch(opts, :exact_body) do
        {:ok, exact} ->
          require_valid_body!(model, exact, opts)
          exact

        :error ->
          normalize_body!(model, IO.iodata_to_binary(request.body), opts)
      end

    %{request | body: body}
  end

  defp normalize_body!(%{auth: {:oauth, _}} = model, body, opts) do
    case Jason.decode(body) do
      {:ok, data} when is_map(data) ->
        # ReqLLM inserts a model/default output cap. SIWC explicitly rejects it.
        normalized =
          data
          |> Map.drop(["max_output_tokens", "max_completion_tokens", "max_tokens"])
          |> Jason.encode!()

        require_valid_body!(model, normalized, opts)
        normalized

      _other ->
        raise ArgumentError, "provider request rejected"
    end
  end

  defp normalize_body!(model, body, opts) do
    require_valid_body!(model, body, opts)
    body
  end

  defp require_valid_body!(model, body, opts) do
    unless ChatModel.validate_exact(model, body, opts) == :ok,
      do: raise(ArgumentError, "provider request rejected")
  end

  defp serialize_tool(tool) do
    ReqLLM.Tool.new!(
      name: BeamWeaver.Core.Tool.name(tool),
      description: BeamWeaver.Core.Tool.description(tool),
      parameter_schema: BeamWeaver.Core.Tool.input_schema(tool),
      callback: fn _args -> {:error, "tool execution requires the authorized agent runtime"} end
    )
  end
end
