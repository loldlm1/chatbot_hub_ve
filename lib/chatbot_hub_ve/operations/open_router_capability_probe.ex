defmodule ChatbotHubVe.Operations.OpenRouterCapabilityProbe do
  @moduledoc """
  Bounded OpenRouter capability probe for request-shape admission.

  Reports contain safe metadata only: scenario, accepted request keys, provider
  status shape, tool-call count, content length, and selected provider metadata.
  """

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.OrchestrationDecision
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilder
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.Tenants.Scope

  @default_model "openai/gpt-oss-120b"
  @scenarios [
    %{
      name: "structured_only",
      response_format?: true,
      tools?: false,
      structured_outputs?: true,
      reasoning: %{effort: "medium", exclude: false}
    },
    %{name: "tools_only", response_format?: false, tools?: true, reasoning: false},
    %{
      name: "tools_require_parameters",
      response_format?: false,
      tools?: true,
      reasoning: false,
      require_parameters?: true
    },
    %{
      name: "tools_parallel_false",
      response_format?: false,
      tools?: true,
      reasoning: false,
      parallel_tool_calls: false
    },
    %{
      name: "tools_structured",
      response_format?: true,
      tools?: true,
      structured_outputs?: true,
      allow_tools_with_response_format?: true,
      reasoning: false
    },
    %{
      name: "tools_structured_reasoning",
      response_format?: true,
      tools?: true,
      structured_outputs?: true,
      allow_tools_with_response_format?: true,
      reasoning: %{effort: "medium", exclude: false}
    },
    %{
      name: "final_structured_tool_choice_none",
      response_format?: true,
      tools?: false,
      structured_outputs?: true,
      tool_choice: "none",
      allow_tool_choice_without_tools?: true,
      reasoning: %{effort: "medium", exclude: false}
    }
  ]

  def dry_run(opts \\ []), do: probe(opts, false)
  def run(opts \\ []), do: probe(opts, true)

  def scenarios, do: Enum.map(@scenarios, & &1.name)

  defp probe(opts, execute?) do
    scenarios = selected_scenarios(opts)

    reports =
      Enum.map(scenarios, fn scenario ->
        scenario
        |> build_probe(opts)
        |> maybe_execute_probe(execute?)
      end)

    {:ok, reports}
  end

  defp selected_scenarios(opts) do
    case Keyword.get(opts, :scenario) do
      scenario when is_binary(scenario) and scenario != "" ->
        Enum.filter(@scenarios, &(&1.name == scenario))

      _other ->
        @scenarios
    end
    |> case do
      [] -> @scenarios
      scenarios -> scenarios
    end
  end

  defp build_probe(scenario, opts) do
    request = request(scenario, opts)
    llm_opts = llm_opts(scenario, request.model, opts)

    case RequestBuilder.build(request, llm_opts) do
      {:ok, body} ->
        {:ok,
         %{
           scenario: scenario.name,
           status: "dry_run",
           model: request.model,
           models: Map.get(body, "models", []),
           body_keys: body |> Map.keys() |> Enum.sort(),
           response_format_sent: Map.has_key?(body, "response_format"),
           structured_outputs_sent: body["structured_outputs"] == true,
           tools_sent: Map.has_key?(body, "tools"),
           tool_choice_sent: Map.has_key?(body, "tool_choice"),
           tool_choice_value: body["tool_choice"],
           parallel_tool_calls_sent: Map.has_key?(body, "parallel_tool_calls"),
           provider_require_parameters: provider_require_parameters(body["provider"]),
           reasoning_sent: Map.has_key?(body, "reasoning"),
           max_tokens: body["max_tokens"],
           http_status: nil,
           finish_reason: nil,
           tool_call_count: nil,
           content_length: nil,
           selected_model: nil,
           openrouter_provider: nil,
           error_type: nil,
           failure_category: nil
         }, request, llm_opts}

      {:error, %Error{} = error} ->
        {:error, scenario.name, error}
    end
  end

  defp maybe_execute_probe({:ok, report, _request, _llm_opts}, false), do: report

  defp maybe_execute_probe({:ok, report, request, llm_opts}, true) do
    case LLM.complete(request, llm_opts) do
      {:ok, %Response{} = response} ->
        report
        |> Map.merge(%{
          status: "passed",
          selected_model: response.model,
          input_tokens: response.usage.input_tokens || 0,
          output_tokens: response.usage.output_tokens || 0,
          http_status: get_in(response.metadata, ["provider_correlation", "http_status"]),
          finish_reason: response.metadata["finish_reason"],
          tool_call_count: length(response.tool_calls || []),
          content_length: String.length(response.content || ""),
          openrouter_provider: selected_openrouter_provider(response.metadata)
        })

      {:error, %Error{} = error} ->
        report
        |> Map.merge(%{
          status: "failed",
          http_status:
            error.metadata["status"] ||
              get_in(error.metadata, ["provider_correlation", "http_status"]),
          error_type: Atom.to_string(error.type),
          failure_category: Error.failure_category(error),
          finish_reason: error.metadata["finish_reason"],
          tool_call_count: 0,
          content_length: error.metadata["message_content_length"],
          openrouter_provider: selected_openrouter_provider(error.metadata)
        })
    end
  end

  defp maybe_execute_probe({:error, scenario, %Error{} = error}, _execute?) do
    %{
      scenario: scenario,
      status: "failed",
      model: nil,
      models: [],
      body_keys: [],
      response_format_sent: nil,
      structured_outputs_sent: nil,
      tools_sent: nil,
      tool_choice_sent: nil,
      tool_choice_value: nil,
      parallel_tool_calls_sent: nil,
      provider_require_parameters: nil,
      reasoning_sent: nil,
      max_tokens: nil,
      http_status: nil,
      finish_reason: nil,
      tool_call_count: nil,
      content_length: nil,
      selected_model: nil,
      openrouter_provider: nil,
      error_type: Atom.to_string(error.type),
      failure_category: Error.failure_category(error)
    }
  end

  defp request(scenario, opts) do
    model = Keyword.get(opts, :model) || @default_model

    Request.new!(probe_scope(), %{
      session_public_id: "chat_sess_openrouter_capability_probe",
      model: model,
      max_output_tokens: Keyword.get(opts, :max_output_tokens, 320),
      messages: messages(scenario),
      metadata: metadata(scenario)
    })
  end

  defp messages(%{tools?: true}) do
    [
      Message.new!(
        :system,
        """
        <probe_contract>
        Decide si necesitas datos de catalogo. Usa solo la salida solicitada.
        </probe_contract>
        """
        |> String.trim()
      ),
      Message.new!(:user, "Busca un producto disponible para una prueba breve.")
    ]
  end

  defp messages(_scenario) do
    [
      Message.new!(
        :system,
        """
        <probe_contract>
        Responde solo con el contrato JSON solicitado.
        </probe_contract>
        """
        |> String.trim()
      ),
      Message.new!(:user, "Confirma que puedes responder con JSON estricto.")
    ]
  end

  defp metadata(%{response_format?: true} = scenario) do
    response_format =
      if Map.get(scenario, :tools?, false) do
        OrchestrationDecision.response_format()
      else
        RecommendationPresentation.response_format()
      end

    %{
      "workflow_phase" =>
        if(Map.get(scenario, :tools?, false), do: "tool_orchestrator", else: "answer"),
      "response_format" => response_format,
      "reasoning" => scenario[:reasoning]
    }
  end

  defp metadata(scenario) do
    %{"workflow_phase" => "answer", "reasoning" => scenario[:reasoning]}
  end

  defp llm_opts(scenario, model, opts) do
    provider_policy =
      LiveOpenRouter.paid_provider_policy(model,
        provider_strategy: Keyword.get(opts, :provider_strategy)
      )
      |> maybe_require_parameters(scenario)

    [
      provider: :openrouter,
      model: model,
      models: Keyword.get(opts, :models, [model]),
      provider_policy: provider_policy,
      tools_enabled: Map.get(scenario, :tools?, false),
      reasoning: Map.get(scenario, :reasoning)
    ]
    |> maybe_put(:structured_outputs, scenario[:structured_outputs?])
    |> maybe_put(:tool_choice, scenario[:tool_choice])
    |> maybe_put(
      :allow_tool_choice_without_tools,
      scenario[:allow_tool_choice_without_tools?]
    )
    |> maybe_put(:allow_tools_with_response_format, scenario[:allow_tools_with_response_format?])
    |> maybe_put(:parallel_tool_calls, Map.get(scenario, :parallel_tool_calls))
    |> maybe_put(:provider_module, Keyword.get(opts, :provider_module))
  end

  defp maybe_require_parameters(policy, %{require_parameters?: true}),
    do: Map.put(policy, :require_parameters, true)

  defp maybe_require_parameters(policy, _scenario), do: policy

  defp provider_require_parameters(policy) when is_map(policy) do
    Map.get(policy, :require_parameters) || Map.get(policy, "require_parameters") || false
  end

  defp provider_require_parameters(_policy), do: nil

  defp selected_openrouter_provider(metadata) when is_map(metadata) do
    metadata
    |> get_in(["openrouter", "providers"])
    |> case do
      [provider | _rest] when is_map(provider) ->
        [
          provider["provider_name"],
          provider["status"],
          provider["latency"] && "#{provider["latency"]}ms"
        ]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join("/")
        |> case do
          "" -> nil
          value -> value
        end

      _other ->
        nil
    end
  end

  defp selected_openrouter_provider(_metadata), do: nil

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp probe_scope do
    %Scope{
      tenant_id: 0,
      tenant_public_id: "tenant_probe",
      status: "active",
      tier: "internal"
    }
  end
end
