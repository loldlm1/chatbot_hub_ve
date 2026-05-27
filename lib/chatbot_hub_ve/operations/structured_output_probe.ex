defmodule ChatbotHubVe.Operations.StructuredOutputProbe do
  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StructuredOutputContract
  alias ChatbotHubVe.Tenants.Scope

  @default_models %{
    "cerebras" => "gpt-oss-120b",
    "openrouter" => "openai/gpt-oss-120b"
  }

  def dry_run(opts \\ []), do: probe(opts, false)
  def run(opts \\ []), do: probe(opts, true)

  defp probe(opts, execute?) do
    with {:ok, provider} <- provider(opts),
         {:ok, schema_kind} <- schema_kind(opts),
         {:ok, request} <- request(provider, schema_kind, opts),
         llm_opts <- llm_opts(provider, request.model, opts),
         {:ok, route} <- LLM.prepare(request, llm_opts) do
      contract = StructuredOutputContract.attempt_metadata(route, llm_opts)

      if execute? do
        execute_probe(route, llm_opts, provider, schema_kind, contract)
      else
        {:ok, base_report(route, "dry_run", provider, schema_kind, contract)}
      end
    else
      {:error, %Error{} = error} -> {:ok, failed_report(error, opts)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp execute_probe(route, llm_opts, provider, schema_kind, contract) do
    started_at = System.monotonic_time(:millisecond)

    case LLM.complete_prepared(route, llm_opts) do
      {:ok, %Response{} = response} ->
        response
        |> validate_response(schema_kind)
        |> case do
          :ok ->
            {:ok,
             route
             |> base_report("passed", provider, schema_kind, contract)
             |> Map.merge(response_report(response, started_at))}

          {:error, %Error{} = error} ->
            {:ok,
             route
             |> base_report("failed", provider, schema_kind, contract)
             |> Map.merge(response_report(response, started_at))
             |> merge_present(error_report(error))}
        end

      {:error, %Error{} = error} ->
        {:ok,
         route
         |> base_report("failed", provider, schema_kind, contract)
         |> Map.merge(error_report(error))
         |> Map.put(:latency_ms, elapsed_ms(started_at))}
    end
  end

  defp base_report(route, status, provider, schema_kind, contract) do
    %{
      status: status,
      provider: provider,
      model: route.model,
      selected_model: route.model,
      schema: Atom.to_string(schema_kind),
      schema_name: contract["structured_output_schema_name"],
      schema_sha256: contract["structured_output_schema_sha256"],
      schema_bytes: contract["structured_output_schema_bytes"],
      strict: contract["structured_output_strict"],
      response_format_sent: contract["response_format_sent"],
      tools_sent: contract["tools_sent"],
      provider_require_parameters: contract["provider_require_parameters"],
      reasoning_enabled: contract["reasoning_enabled"],
      reasoning_effort: contract["reasoning_effort"],
      reasoning_format: contract["reasoning_format"],
      reasoning_exclude: contract["reasoning_exclude"],
      reasoning_policy: contract["reasoning_policy"],
      error_type: nil,
      failure_category: nil,
      contract_failure: nil,
      response_parse_error: nil,
      finish_reason: nil,
      choice_count: nil,
      message_content_type: nil,
      message_content_length: nil,
      message_reasoning_type: nil,
      message_reasoning_length: nil,
      message_reasoning_details_count: nil,
      message_refusal_present: nil,
      provider_http_status: nil,
      input_tokens: 0,
      output_tokens: 0,
      response_sha256: nil,
      response_bytes: 0,
      latency_ms: nil
    }
  end

  defp failed_report(%Error{} = error, opts) do
    provider =
      opts
      |> Keyword.get(:provider)
      |> provider_name()

    %{
      status: "failed",
      provider: provider || "unknown",
      model: Keyword.get(opts, :model),
      selected_model: Keyword.get(opts, :model),
      schema: opts |> Keyword.get(:schema, :planner) |> to_string(),
      schema_name: nil,
      schema_sha256: nil,
      schema_bytes: 0,
      strict: nil,
      response_format_sent: nil,
      tools_sent: nil,
      provider_require_parameters: nil,
      reasoning_enabled: nil,
      reasoning_effort: nil,
      reasoning_format: nil,
      reasoning_exclude: nil,
      reasoning_policy: nil,
      input_tokens: 0,
      output_tokens: 0,
      response_sha256: nil,
      response_bytes: 0,
      latency_ms: nil
    }
    |> Map.merge(error_report(error))
  end

  defp response_report(%Response{} = response, started_at) do
    %{
      selected_model: response.model,
      input_tokens: response.usage.input_tokens || 0,
      output_tokens: response.usage.output_tokens || 0,
      response_sha256: sha256(response.content),
      response_bytes: byte_size(response.content || ""),
      finish_reason: response.metadata["finish_reason"],
      message_content_type: response.metadata["message_content_type"],
      message_content_length: response.metadata["message_content_length"],
      message_reasoning_type: response.metadata["message_reasoning_type"],
      message_reasoning_length: response.metadata["message_reasoning_length"],
      message_reasoning_details_count: response.metadata["message_reasoning_details_count"],
      message_refusal_present: response.metadata["message_refusal_present"],
      provider_http_status: get_in(response.metadata, ["provider_correlation", "http_status"]),
      latency_ms: response.latency_ms || elapsed_ms(started_at)
    }
  end

  defp error_report(%Error{} = error) do
    %{
      error_type: Atom.to_string(error.type),
      failure_category: Error.failure_category(error),
      contract_failure: error.metadata["contract_failure"],
      response_parse_error: error.metadata["response_parse_error"],
      finish_reason: error.metadata["finish_reason"],
      choice_count: error.metadata["choice_count"],
      message_content_type: error.metadata["message_content_type"],
      message_content_length: error.metadata["message_content_length"],
      message_reasoning_type: error.metadata["message_reasoning_type"],
      message_reasoning_length: error.metadata["message_reasoning_length"],
      message_reasoning_details_count: error.metadata["message_reasoning_details_count"],
      message_refusal_present: error.metadata["message_refusal_present"],
      provider_http_status:
        error.metadata["status"] ||
          get_in(error.metadata, ["provider_correlation", "http_status"])
    }
  end

  defp validate_response(%Response{} = response, :planner) do
    case PlannerDecision.from_response(response) do
      {:ok, _decision} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp validate_response(%Response{} = response, :final_answer) do
    case RecommendationPresentation.normalize_response(response, nil) do
      {:ok, _response, _presentation} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp request(provider, schema_kind, opts) do
    model =
      Keyword.get(opts, :model) ||
        opts |> Keyword.get(:models, []) |> List.wrap() |> List.first() ||
        Map.fetch!(@default_models, provider)

    Request.new(probe_scope(), %{
      session_public_id: "chat_sess_structured_probe",
      model: model,
      messages: messages(schema_kind),
      max_output_tokens:
        Keyword.get(opts, :max_output_tokens, default_max_output_tokens(schema_kind)),
      metadata: %{
        "workflow_phase" => workflow_phase(schema_kind),
        "reasoning" => reasoning(provider, opts),
        "reasoning_effort" => Keyword.get(opts, :reasoning_effort),
        "response_format" => response_format(schema_kind)
      }
    })
  end

  defp messages(:planner) do
    [
      Message.new!(:system, PromptBuilder.planner_prompt()),
      Message.new!(:user, "Hola")
    ]
  end

  defp messages(:final_answer) do
    [
      Message.new!(:system, PromptBuilder.system_prompt()),
      Message.new!(:user, "Responde una ayuda breve sin productos conectados.")
    ]
  end

  defp response_format(:planner), do: PlannerDecision.response_format()
  defp response_format(:final_answer), do: RecommendationPresentation.response_format()

  defp workflow_phase(:planner), do: "planner"
  defp workflow_phase(:final_answer), do: "final_answer"

  defp llm_opts("cerebras", model, opts) do
    [
      provider: :cerebras,
      model: model,
      tools_enabled: false
    ]
    |> maybe_put(:provider_module, Keyword.get(opts, :provider_module))
    |> maybe_put(:reasoning, reasoning_opt(opts))
    |> maybe_put(:reasoning_effort, Keyword.get(opts, :reasoning_effort))
  end

  defp llm_opts("openrouter", model, opts) do
    [
      provider: :openrouter,
      model: model,
      models: Keyword.get(opts, :models, [model]),
      tools_enabled: false,
      provider_policy: provider_policy(model, opts),
      reasoning: reasoning_opt(opts)
    ]
    |> maybe_put(:provider_module, Keyword.get(opts, :provider_module))
  end

  defp reasoning("cerebras", opts) do
    case Keyword.get(opts, :reasoning_effort) do
      effort when is_binary(effort) and effort != "" -> %{effort: effort}
      _other -> %{effort: "medium"}
    end
  end

  defp reasoning("openrouter", opts) do
    case Keyword.get(opts, :reasoning) do
      false -> nil
      value when is_map(value) -> value
      _other -> %{effort: "medium", exclude: false}
    end
  end

  defp reasoning_opt(opts) do
    case Keyword.fetch(opts, :reasoning) do
      {:ok, true} -> nil
      {:ok, value} -> value
      :error -> nil
    end
  end

  defp provider_policy(model_id, opts) do
    case ModelCatalog.fetch(model_id) do
      {:ok, %{route_type: :free}} ->
        LiveOpenRouter.free_provider_policy(model_id)

      _other ->
        LiveOpenRouter.paid_provider_policy(model_id,
          provider_strategy: Keyword.get(opts, :openrouter_provider_strategy)
        )
    end
  end

  defp provider(opts) do
    case provider_name(Keyword.get(opts, :provider)) do
      provider when provider in ["cerebras", "openrouter"] -> {:ok, provider}
      _other -> {:error, :invalid_provider}
    end
  end

  defp schema_kind(opts) do
    case Keyword.get(opts, :schema, :planner) do
      value when value in [:planner, "planner"] -> {:ok, :planner}
      value when value in [:final_answer, "final_answer", "answer"] -> {:ok, :final_answer}
      _other -> {:error, :invalid_schema}
    end
  end

  defp provider_name(nil), do: nil
  defp provider_name(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_name(provider) when is_binary(provider), do: provider
  defp provider_name(_provider), do: nil

  defp probe_scope do
    %Scope{
      tenant_id: 0,
      tenant_public_id: "ten_structured_probe",
      status: "active",
      tier: "internal"
    }
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, ""), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp default_max_output_tokens(_schema_kind) do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:max_output_tokens, 2_000)
  end

  defp merge_present(report, extra) when is_map(extra) do
    Map.merge(report, reject_absent(extra))
  end

  defp reject_absent(map) do
    Map.reject(map, fn {_key, value} -> is_nil(value) or value == "" end)
  end

  defp sha256(content) when is_binary(content) and content != "",
    do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  defp sha256(_content), do: nil

  defp elapsed_ms(started_at), do: System.monotonic_time(:millisecond) - started_at
end
