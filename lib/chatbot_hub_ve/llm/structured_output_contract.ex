defmodule ChatbotHubVe.LLM.StructuredOutputContract do
  @moduledoc """
  Safe request-contract proof for structured-output provider attempts.

  This module intentionally records only request shape and hashes. It must not
  persist raw prompts, raw provider bodies, credentials, or full schema bodies.
  """

  alias ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig, as: CerebrasRuntimeConfig
  alias ChatbotHubVe.LLM.Providers.OpenRouter.Plugins, as: OpenRouterPlugins
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RuntimeConfig, as: OpenRouterRuntimeConfig
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Tools

  @version 1

  def attempt_metadata(
        %{provider_name: provider, model: model, request: %Request{} = request},
        opts
      ) do
    provider = provider_name(provider)
    response_format = provider_response_format(provider, request.metadata["response_format"])
    schema = get_in(response_format || %{}, ["json_schema", "schema"])
    schema_json = safe_json(schema)
    provider_policy = provider_policy(provider, opts)
    reasoning = reasoning_metadata(provider, request, opts)
    plugin_ids = plugin_ids(provider, response_format, opts)

    %{
      "structured_output_contract_version" => @version,
      "structured_output_requested" => structured_response_format?(response_format),
      "structured_output_strict" => strict?(response_format),
      "structured_output_schema_name" => get_in(response_format || %{}, ["json_schema", "name"]),
      "structured_output_schema_sha256" => sha256(schema_json),
      "structured_output_schema_bytes" => byte_size(schema_json),
      "structured_output_provider" => provider,
      "structured_output_model" => model,
      "structured_output_phase" => request.metadata["workflow_phase"],
      "response_format_sent" => structured_response_format?(response_format),
      "structured_outputs_sent" => structured_outputs_sent?(request, opts),
      "tools_sent" => tools_sent?(provider, response_format, opts),
      "tool_choice_sent" => tool_choice_sent?(provider, response_format, opts),
      "tool_choice_value" => tool_choice_value(provider, response_format, opts),
      "final_tool_choice_none_sent" =>
        final_tool_choice_none_sent?(provider, response_format, opts),
      "parallel_tool_calls_sent" => Keyword.has_key?(opts, :parallel_tool_calls),
      "stream" => Keyword.get(opts, :stream, false),
      "plugins_sent" => plugin_ids != [],
      "plugin_ids" => plugin_ids,
      "response_healing_requested" =>
        response_healing_requested?(provider, response_format, opts),
      "provider_require_parameters" => require_parameters?(provider_policy),
      "reasoning_enabled" => reasoning.enabled?,
      "reasoning_effort" => reasoning.effort,
      "reasoning_format" => reasoning.format,
      "reasoning_exclude" => reasoning.exclude,
      "reasoning_policy" => reasoning_policy(provider, reasoning, opts)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  def attempt_metadata(_route, _opts), do: %{}

  def provider_response_format(provider, response_format) when is_map(response_format) do
    case provider_name(provider) do
      "cerebras" ->
        update_in(response_format, ["json_schema", "schema"], &drop_provider_unsupported/1)

      "openrouter" ->
        update_in(response_format, ["json_schema", "schema"], &drop_provider_unsupported/1)

      _provider ->
        response_format
    end
  end

  def provider_response_format(_provider, _response_format), do: nil

  def structured_response_format?(%{"type" => "json_schema", "json_schema" => %{} = json_schema})
      when map_size(json_schema) > 0,
      do: true

  def structured_response_format?(_response_format), do: false

  defp strict?(%{"json_schema" => %{"strict" => true}}), do: true
  defp strict?(_response_format), do: false

  defp tools_sent?(provider, response_format, opts) do
    tools = Keyword.get(opts, :tools) || request_tools(opts)

    cond do
      not (is_list(tools) and tools != []) ->
        false

      structured_response_format?(response_format) and provider == "cerebras" ->
        false

      structured_response_format?(response_format) ->
        false

      true ->
        true
    end
  end

  defp structured_outputs_sent?(%Request{} = request, opts) do
    Keyword.get(opts, :structured_outputs) == true or
      request.metadata["structured_outputs"] == true
  end

  defp tool_choice_sent?(provider, response_format, opts) do
    tools_sent?(provider, response_format, opts) or
      (Keyword.get(opts, :allow_tool_choice_without_tools) == true and
         Keyword.has_key?(opts, :tool_choice))
  end

  defp tool_choice_value(provider, response_format, opts) do
    if tool_choice_sent?(provider, response_format, opts) do
      Keyword.get(opts, :tool_choice, "auto")
    end
  end

  defp final_tool_choice_none_sent?(provider, response_format, opts) do
    provider == "openrouter" and structured_response_format?(response_format) and
      tool_choice_value(provider, response_format, opts) == "none"
  end

  defp plugin_ids(provider, response_format, opts) do
    if provider == "openrouter" do
      OpenRouterPlugins.plugin_ids(response_format, opts)
    else
      []
    end
  end

  defp response_healing_requested?(provider, response_format, opts) do
    provider == "openrouter" and
      OpenRouterPlugins.response_healing_requested?(response_format, opts)
  end

  defp request_tools(opts) do
    if Keyword.get(opts, :tools_enabled, false), do: Tools.openrouter_tools(opts), else: []
  end

  defp provider_policy("openrouter", opts),
    do: Keyword.get(opts, :provider_policy) || OpenRouterRuntimeConfig.config()[:provider]

  defp provider_policy(_provider, _opts), do: nil

  defp require_parameters?(policy) when is_map(policy) do
    Map.get(policy, :require_parameters) || Map.get(policy, "require_parameters") || false
  end

  defp require_parameters?(_policy), do: nil

  defp reasoning_metadata("cerebras", %Request{} = request, opts) do
    disabled? = Keyword.get(opts, :reasoning) == false

    effort =
      if disabled? do
        nil
      else
        Keyword.get(opts, :reasoning_effort) ||
          request.metadata["reasoning_effort"] ||
          reasoning_effort_from(request.metadata["reasoning"]) ||
          CerebrasRuntimeConfig.config()[:reasoning_effort]
      end

    %{
      enabled?: not disabled? and is_binary(effort) and effort != "",
      effort: effort,
      format:
        Keyword.get(opts, :reasoning_format) || CerebrasRuntimeConfig.config()[:reasoning_format],
      exclude: nil
    }
  end

  defp reasoning_metadata("openrouter", %Request{} = request, opts) do
    case Keyword.fetch(opts, :reasoning) do
      {:ok, false} ->
        %{enabled?: false, effort: nil, format: nil, exclude: nil}

      _other ->
        reasoning =
          opts
          |> Keyword.get(:reasoning)
          |> Kernel.||(request.metadata["reasoning"])
          |> Kernel.||(%{})
          |> ReasoningPolicy.apply_effort_override(
            request.metadata["workflow_phase"],
            Keyword.get(opts, :reasoning_effort_overrides, %{})
          )
          |> normalize_reasoning_metadata()

        %{
          enabled?: is_map(reasoning) and map_size(reasoning) > 0,
          effort: map_value(reasoning, :effort),
          format: nil,
          exclude: map_value(reasoning, :exclude)
        }
    end
  end

  defp reasoning_metadata(_provider, %Request{} = request, opts) do
    disabled? = Keyword.get(opts, :reasoning) == false
    effort = if(disabled?, do: nil, else: request.metadata["reasoning_effort"])

    %{enabled?: not disabled? and not is_nil(effort), effort: effort, format: nil, exclude: nil}
  end

  defp reasoning_effort_from(%{effort: effort}) when is_binary(effort), do: effort
  defp reasoning_effort_from(%{"effort" => effort}) when is_binary(effort), do: effort
  defp reasoning_effort_from(_reasoning), do: nil

  defp normalize_reasoning_metadata(reasoning) do
    case ReasoningPolicy.validate(reasoning) do
      {:ok, normalized} -> normalized
      {:error, _error} -> reasoning
    end
  end

  defp map_value(map, key) when is_map(map) do
    cond do
      Map.has_key?(map, key) -> Map.get(map, key)
      Map.has_key?(map, to_string(key)) -> Map.get(map, to_string(key))
      true -> nil
    end
  end

  defp map_value(_map, _key), do: nil

  defp reasoning_policy(_provider, _reasoning, opts) do
    case Keyword.get(opts, :reasoning_policy) do
      policy when is_binary(policy) and policy != "" -> policy
      _other -> nil
    end
  end

  defp drop_provider_unsupported(%{} = schema) do
    schema
    |> Map.drop(["maxItems", "maxLength", "minLength"])
    |> Map.new(fn {key, value} -> {key, drop_provider_unsupported(value)} end)
  end

  defp drop_provider_unsupported(values) when is_list(values) do
    Enum.map(values, &drop_provider_unsupported/1)
  end

  defp drop_provider_unsupported(value), do: value

  defp safe_json(value) when is_map(value) or is_list(value), do: Jason.encode!(value)
  defp safe_json(_value), do: ""

  defp sha256(""), do: nil
  defp sha256(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)

  defp provider_name(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_name(provider) when is_binary(provider), do: provider
  defp provider_name(provider), do: inspect(provider)
end
