defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RequestBuilder do
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ModelCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.Plugins
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RuntimeConfig
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputContract

  def build(%Request{} = request, opts \\ []) do
    with {:ok, models} <- models(request, opts),
         :ok <- validate_models(models, opts),
         {:ok, messages} <- messages(request.messages),
         {:ok, reasoning} <- reasoning(request, opts) do
      {:ok,
       %{
         "models" => models,
         "messages" => messages,
         "max_tokens" => max_tokens(request, opts),
         "reasoning" => reasoning,
         "provider" => provider_policy(opts),
         "stream" => Keyword.get(opts, :stream, false),
         "session_id" => String.slice(request.session_public_id, 0, 256),
         "metadata" => metadata(request)
       }
       |> maybe_put_response_format(request)
       |> maybe_put_structured_outputs(request, opts)
       |> maybe_put_tools(opts)
       |> maybe_put_tool_choice_without_tools(opts)
       |> maybe_put_plugins(opts)
       |> reject_empty()}
    end
  end

  defp models(%Request{} = request, opts) do
    configured_models =
      opts[:models] ||
        openrouter_config()
        |> Keyword.get(:models, [])

    models =
      cond do
        is_list(configured_models) and configured_models != [] ->
          configured_models

        is_binary(request.model) and request.model != "" ->
          [request.model]

        true ->
          []
      end
      |> Enum.filter(&is_binary/1)

    if models == [] do
      {:error, Error.configuration_error("No OpenRouter models configured")}
    else
      {:ok, models}
    end
  end

  defp validate_models(models, opts) do
    if Keyword.get(opts, :skip_model_catalog_validation) == true do
      :ok
    else
      validate_catalog_models(models)
    end
  end

  defp validate_catalog_models(models) do
    Enum.reduce_while(models, :ok, fn model_id, :ok ->
      case require_validated_capabilities(model_id, ModelCatalog.strict_runtime_capabilities()) do
        {:ok, _model} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp require_validated_capabilities(model_id, capabilities) when is_list(capabilities) do
    with {:ok, %OpenRouterModel{} = model} <- OpenRouterCatalog.fetch_model_by_model_id(model_id),
         true <- model.status == "validated" and model.enabled do
      missing =
        Enum.reject(capabilities, fn capability ->
          capability_enabled?(model.capabilities || %{}, capability)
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
    else
      _reason ->
        {:error,
         Error.configuration_error("LLM model is not allowed", %{
           model: model_id |> to_string() |> String.slice(0, 160)
         })}
    end
  end

  defp capability_enabled?(capabilities, capability) do
    Map.get(capabilities, capability) == true or
      Map.get(capabilities, Atom.to_string(capability)) == true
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

  defp max_tokens(%Request{} = request, opts) do
    opts[:max_tokens] ||
      opts[:max_completion_tokens] ||
      request.max_output_tokens ||
      openrouter_config()[:max_completion_tokens] ||
      llm_config()[:max_output_tokens] ||
      2_000
  end

  defp reasoning(%Request{} = request, opts) do
    case Keyword.fetch(opts, :reasoning) do
      {:ok, false} ->
        {:ok, nil}

      _other ->
        opts[:reasoning]
        |> Kernel.||(request.metadata["reasoning"])
        |> Kernel.||(openrouter_config()[:reasoning])
        |> ReasoningPolicy.apply_effort_override(
          request.metadata["workflow_phase"],
          Keyword.get(opts, :reasoning_effort_overrides, %{})
        )
        |> ReasoningPolicy.validate()
    end
  end

  defp provider_policy(opts) do
    opts
    |> Keyword.get(:provider_policy, openrouter_config()[:provider])
    |> strip_internal_provider_policy()
  end

  defp strip_internal_provider_policy(%{} = policy),
    do:
      Map.drop(policy, [
        :strategy,
        "strategy",
        :profile,
        "profile",
        :degraded_from_profile,
        "degraded_from_profile",
        :score_explanation,
        "score_explanation",
        :score_explanations,
        "score_explanations"
      ])

  defp strip_internal_provider_policy(policy), do: policy

  defp metadata(%Request{} = request) do
    base =
      %{
        "session_public_id" => request.session_public_id,
        "retrieval_trace_public_id" => get_in(request.metadata, ["grounding", "trace_public_id"])
      }
      |> Map.merge(scope_metadata(request))

    base
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Enum.take(16)
    |> Map.new(fn {key, value} ->
      {String.slice(to_string(key), 0, 64), value |> to_string() |> String.slice(0, 512)}
    end)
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
        |> maybe_put_parallel_tool_calls(opts)
    end
  end

  defp scope_metadata(%Request{tenant_scope: %{tenant_public_id: tenant_public_id}}) do
    %{
      "scope_type" => "tenant",
      "tenant_public_id" => tenant_public_id
    }
  end

  defp scope_metadata(%Request{runtime_scope: %{scope_type: "organization"} = scope}) do
    %{
      "scope_type" => "organization",
      "organization_public_id" => scope.organization_public_id,
      "assistant_role" => scope.role,
      "allowed_tenant_count" => length(scope.allowed_tenant_ids || [])
    }
  end

  defp scope_metadata(%Request{runtime_scope: %{scope_type: "tenant"} = scope}) do
    %{
      "scope_type" => "tenant",
      "tenant_public_id" => scope.tenant_public_id,
      "assistant_role" => scope.role
    }
  end

  defp scope_metadata(%Request{}), do: %{}

  defp maybe_put_tool_choice_without_tools(body, opts) do
    if Keyword.get(opts, :allow_tool_choice_without_tools) == true and
         Keyword.has_key?(opts, :tool_choice) and not Map.has_key?(body, "tool_choice") do
      Map.put(body, "tool_choice", Keyword.fetch!(opts, :tool_choice))
    else
      body
    end
  end

  defp maybe_put_parallel_tool_calls(body, opts) do
    if Keyword.has_key?(opts, :parallel_tool_calls) do
      Map.put(body, "parallel_tool_calls", Keyword.get(opts, :parallel_tool_calls))
    else
      body
    end
  end

  defp maybe_put_response_format(body, %Request{metadata: %{"response_format" => response_format}})
       when is_map(response_format) do
    Map.put(
      body,
      "response_format",
      StructuredOutputContract.provider_response_format(:openrouter, response_format)
    )
  end

  defp maybe_put_response_format(body, _request), do: body

  defp maybe_put_structured_outputs(body, %Request{} = request, opts) do
    structured_outputs =
      cond do
        Keyword.has_key?(opts, :structured_outputs) ->
          Keyword.get(opts, :structured_outputs)

        Map.has_key?(request.metadata, "structured_outputs") ->
          request.metadata["structured_outputs"]

        true ->
          nil
      end

    if structured_outputs == true do
      Map.put(body, "structured_outputs", true)
    else
      body
    end
  end

  defp maybe_put_plugins(body, opts) do
    plugins =
      Plugins.request_plugins(
        body["response_format"],
        Keyword.put(opts, :stream, body["stream"] == true)
      )

    if plugins == [] do
      body
    else
      Map.put(body, "plugins", plugins)
    end
  end

  defp request_tools(opts) do
    if Keyword.get(opts, :tools_enabled, false) do
      AgenticAssistantPlatformVe.LLM.Tools.openrouter_tools(opts)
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

  defp openrouter_config, do: RuntimeConfig.config()
  defp llm_config, do: Application.get_env(:agentic_assistant_platform_ve, :llm, [])
end
