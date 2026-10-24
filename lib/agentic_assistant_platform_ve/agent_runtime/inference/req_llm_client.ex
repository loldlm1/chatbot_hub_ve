defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClient do
  @moduledoc "Single-dispatch ReqLLM transport with a final endpoint and canonical-body guard."
  alias AgenticAssistantPlatformVe.AgentRuntime.Lease

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    ChatModel,
    Dispatch.Permit,
    ProviderError,
    Router,
    Settlement
  }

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
    case {opts[:dispatch_permit], opts[:lease]} do
      {%Permit{} = permit, %Lease{}} -> start_admitted_stream(model, context, opts, permit)
      _ -> {:error, :dispatch_required}
    end
  end

  defp start_admitted_stream(model, context, opts, permit) do
    case ReqLLM.stream_text(descriptor(model), context, options(model, opts)) do
      {:ok, response} ->
        tapped = Stream.map(response.stream, &capture_accounting(permit, &1))

        {:ok, ReqLLM.StreamResponse.events(%{response | stream: tapped}),
         fn outcome ->
           try do
             ReqLLM.StreamResponse.close(response)
           after
             finish_attempt(permit, outcome)
           end
         end}

      {:error, reason} ->
        category = ProviderError.classify(reason)
        finish_attempt(permit, ProviderError.outcome(category))
        {:error, category}
    end
  rescue
    _exception ->
      finish_attempt(permit, :ineligible)
      {:error, :provider_ineligible}
  end

  @doc false
  def options(model, opts) do
    opts
    |> provider_options(model)
    |> normalize_reasoning()
    |> normalize_response_format()
    |> Keyword.drop([
      :exact_body,
      :test_owner,
      :test_events,
      :trace?,
      :retry,
      :dispatch_permit,
      :lease
    ])
    |> Keyword.update(:tools, [], &Enum.map(&1, fn tool -> serialize_tool(tool) end))
    |> Keyword.put(:max_retries, 0)
    |> Keyword.put(:req_http_options, retry: false, redirect: false)
    |> Keyword.put(:on_finch_request, &admit_request(model, &1, opts))
  end

  # ReqLLM's provider options require atom wrapper keys. The schema remains a
  # JSON map; only these fixed protocol keys are converted, never model input.
  defp normalize_response_format(opts) do
    case opts[:response_format] do
      %{
        "type" => "json_schema",
        "json_schema" => %{"name" => name, "strict" => true, "schema" => schema}
      } ->
        Keyword.put(opts, :response_format, %{
          type: "json_schema",
          json_schema: %{name: name, strict: true, schema: schema}
        })

      _ ->
        opts
    end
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
    policy =
      case opts[:dispatch_permit] do
        %Permit{quote: %{wire_policy: policy}} -> policy
        _ -> %{allow_fallbacks: false, require_parameters: true, data_collection: "deny"}
      end

    Keyword.put(opts, :provider_options, openrouter_provider: policy)
  end

  defp provider_options(opts, %{provider: :openai, auth: {:oauth, _}}) do
    Keyword.update(opts, :provider_options, [include: []], &Keyword.put(&1, :include, []))
  end

  defp provider_options(opts, _), do: opts

  @doc false
  def admit_request(model, request, opts) do
    with %Permit{} = permit <- opts[:dispatch_permit],
         %Lease{} = lease <- opts[:lease],
         true <-
           {permit.provider, permit.model, permit.reasoning, permit.auth} ==
             {model.provider, model.model, model.reasoning, model.auth} do
      request = guard_request(model, request, opts)
      input_bound = byte_size(request.body) * 2 + 1024

      auth =
        Enum.filter(request.headers, fn {name, _} -> String.downcase(name) == "authorization" end)

      forbidden =
        Enum.any?(request.headers, fn {name, _} ->
          String.downcase(name) in [
            "openai-organization",
            "openai-project",
            "x-api-key",
            "x-openrouter-api-key"
          ]
        end)

      data = Jason.decode!(request.body)

      cap_valid =
        model.provider != :openrouter or
          (data["max_tokens"] == permit.max_tokens and is_nil(data["max_completion_tokens"]))

      unless input_bound <= permit.input_tokens and cap_valid and not forbidden and
               match?([{_, _}], auth) and
               Plug.Crypto.secure_compare(elem(hd(auth), 1), "Bearer " <> elem(permit.auth, 1)),
             do: raise(ArgumentError, "provider dispatch rejected")

      case Router.start(permit, lease, request.body) do
        {:ok, dispatch}
        when dispatch.model == model.model and dispatch.reasoning == model.reasoning ->
          request

        _ ->
          raise ArgumentError, "provider dispatch rejected"
      end
    else
      _ -> raise ArgumentError, "provider dispatch rejected"
    end
  end

  @doc false
  def capture_accounting(permit, %ReqLLM.StreamChunk{type: :meta, metadata: metadata} = chunk) do
    id = metadata[:response_id]
    usage = metadata[:usage]
    cost = if is_map(usage), do: usage["cost"]
    if is_map(usage), do: Settlement.observe_usage(permit, usage)

    if id || not is_nil(cost) do
      case Settlement.observe(permit, id, cost) do
        {:ok, %{outcome: "ineligible"}} -> raise "provider accounting unavailable"
        {:ok, _} -> :ok
        _ -> raise "provider accounting unavailable"
      end
    end

    chunk
  end

  def capture_accounting(_permit, chunk), do: chunk

  defp finish_attempt(permit, outcome) do
    case Settlement.close(permit, outcome) do
      {:error, :dispatch_not_sent} -> Settlement.release_unsent(permit)
      result -> result
    end
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    :exit, _ -> {:error, :accounting_unavailable}
  end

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
        # Opt out of SDK reasoning-content defaults; omit its empty include field.
        data = if data["include"] == [], do: Map.delete(data, "include"), else: data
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
