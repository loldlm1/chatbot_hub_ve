defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.RequestPolicy do
  @moduledoc false
  alias BeamWeaver.Core.Tool

  @oauth_fields ~w(model input instructions tools tool_choice parallel_tool_calls reasoning text store stream)
  @api_fields @oauth_fields ++ ~w(max_output_tokens temperature top_p)
  @openrouter_fields ~w(model messages tools tool_choice parallel_tool_calls reasoning reasoning_effort stream stream_options max_tokens max_completion_tokens temperature top_p provider usage n response_format)

  def validate(model, body, opts) when is_binary(body) and byte_size(body) <= 1_048_576 do
    with {:ok, %{"model" => id, "stream" => true} = data} <- Jason.decode(body),
         true <- id == model.model,
         true <- oauth_fields?(model, data, opts),
         true <- reasoning?(model, data),
         true <- response_format?(model.provider, data, opts[:response_format]),
         true <- inputs?(model.provider, data),
         true <- tools?(model.provider, Map.get(data, "tools", []), opts[:tools] || []),
         true <- choice?(data["tool_choice"], opts[:tool_choice]) do
      :ok
    else
      _ -> {:error, :invalid_exact_request}
    end
  rescue
    _ -> {:error, :invalid_exact_request}
  end

  def validate(_, _, _), do: {:error, :invalid_exact_request}

  defp response_format?(:openrouter, data, nil), do: not Map.has_key?(data, "response_format")
  defp response_format?(:openai, data, nil), do: is_nil(get_in(data, ["text", "format"]))

  defp response_format?(
         provider,
         data,
         %{
           "type" => "json_schema",
           "json_schema" => %{"name" => name, "strict" => true, "schema" => schema} = json
         } = expected
       )
       when is_binary(name) and is_map(schema) do
    valid = Regex.match?(~r/\A[A-Za-z0-9_-]{1,64}\z/, name)

    case provider do
      :openrouter ->
        valid and data["response_format"] == expected

      :openai ->
        valid and get_in(data, ["text", "format"]) == Map.put(json, "type", "json_schema")
    end
  end

  defp response_format?(_, _, _), do: false

  defp oauth_fields?(%{auth: {:oauth, _}}, data, _opts),
    do: data["store"] == false and Enum.all?(Map.keys(data), &(&1 in @oauth_fields))

  defp oauth_fields?(%{provider: :openai}, data, _opts), do: keys?(data, @api_fields)

  defp oauth_fields?(%{provider: :openrouter}, data, opts),
    do:
      keys?(data, @openrouter_fields) and data["n"] in [nil, 1] and
        provider_policy?(data["provider"], opts)

  defp provider_policy?(policy, opts) do
    case opts[:dispatch_permit] do
      %AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch.Permit{
        quote: %{wire_policy: expected}
      } ->
        policy == expected

      _ ->
        provider_policy?(policy)
    end
  end

  defp provider_policy?(policy) when is_map(policy),
    do:
      policy == %{
        "allow_fallbacks" => false,
        "require_parameters" => true,
        "data_collection" => "deny"
      }

  defp provider_policy?(_), do: false

  defp reasoning?(%{reasoning: nil}, data),
    do: data["reasoning"] in [nil, %{}] and is_nil(data["reasoning_effort"])

  defp reasoning?(%{provider: :openai, reasoning: effort}, data),
    do: data["reasoning"] == %{"effort" => effort}

  defp reasoning?(%{reasoning: effort}, data),
    do:
      (data["reasoning"] == %{"effort" => effort} or data["reasoning_effort"] == effort) and
        (is_nil(data["reasoning"]) or data["reasoning"] == %{"effort" => effort}) and
        (is_nil(data["reasoning_effort"]) or data["reasoning_effort"] == effort)

  defp inputs?(:openai, %{"input" => input}) when is_list(input), do: Enum.all?(input, &input?/1)

  defp inputs?(:openrouter, %{"messages" => messages}) when is_list(messages),
    do: Enum.all?(messages, &chat_message?/1)

  defp inputs?(_, _), do: false

  defp input?(
         %{"type" => "function_call", "call_id" => id, "name" => name, "arguments" => args} = item
       ),
       do:
         keys?(item, ~w(type call_id name arguments id status)) and is_binary(id) and
           is_binary(name) and is_binary(args)

  defp input?(%{"type" => "function_call_output", "call_id" => id, "output" => output} = item),
    do: keys?(item, ~w(type call_id output id status)) and is_binary(id) and is_binary(output)

  defp input?(%{"role" => role, "content" => content} = item),
    do:
      role in ~w(system developer user assistant) and keys?(item, ~w(type role content)) and
        item["type"] in [nil, "message"] and content?(content)

  defp input?(_), do: false

  defp chat_message?(%{"role" => role, "content" => content} = item),
    do:
      role in ~w(system developer user assistant tool) and
        keys?(item, ~w(role content name tool_call_id tool_calls)) and
        (is_nil(content) or content?(content)) and chat_calls?(Map.get(item, "tool_calls", []))

  defp chat_message?(_), do: false
  defp content?(text) when is_binary(text), do: true

  defp content?(parts) when is_list(parts),
    do:
      Enum.all?(parts, fn
        %{"type" => type, "text" => text} = part ->
          type in ~w(text input_text output_text) and is_binary(text) and
            keys?(part, ~w(type text))

        _ ->
          false
      end)

  defp content?(_), do: false

  defp chat_calls?(calls) when is_list(calls),
    do:
      Enum.all?(calls, fn
        %{
          "type" => "function",
          "id" => id,
          "function" => %{"name" => name, "arguments" => args} = function
        } = call ->
          is_binary(id) and is_binary(name) and is_binary(args) and
            keys?(call, ~w(type id function)) and keys?(function, ~w(name arguments))

        _ ->
          false
      end)

  defp chat_calls?(_), do: false

  defp tools?(provider, actual, granted) when is_list(actual) and is_list(granted) do
    expected =
      Enum.map(granted, fn tool ->
        %{
          "type" => "function",
          "name" => Tool.name(tool),
          "description" => Tool.description(tool),
          "parameters" => tool |> Tool.input_schema() |> Jason.encode!() |> Jason.decode!(),
          "strict" => false
        }
      end)

    normalized = Enum.map(actual, &normalize_tool(provider, &1))

    length(normalized) == length(Enum.uniq_by(normalized, & &1["name"])) and
      Enum.sort(normalized) == Enum.sort(expected)
  end

  defp tools?(_, _, _), do: false

  defp normalize_tool(:openrouter, %{"type" => "function", "function" => function} = tool)
       when map_size(tool) == 2,
       do: normalize_tool(:openai, Map.put(function, "type", "function"))

  defp normalize_tool(_, tool) when is_map(tool) do
    if keys?(tool, ~w(type name description parameters strict)) and tool["type"] == "function",
      do: Map.put_new(tool, "strict", false),
      else: %{"invalid" => true}
  end

  defp normalize_tool(_, _), do: %{"invalid" => true}
  defp choice?(actual, expected), do: normalize_choice(actual) == normalize_choice(expected)
  defp normalize_choice(nil), do: "auto"

  defp normalize_choice(choice) when choice in [:auto, :none, :required],
    do: Atom.to_string(choice)

  defp normalize_choice(%{type: "tool", name: name}), do: %{"type" => "function", "name" => name}

  defp normalize_choice(%{type: "function", function: %{name: name}}),
    do: %{"type" => "function", "name" => name}

  defp normalize_choice(%{"type" => "function", "function" => %{"name" => name}}),
    do: %{"type" => "function", "name" => name}

  defp normalize_choice(choice) when is_map(choice),
    do: choice |> Jason.encode!() |> Jason.decode!()

  defp normalize_choice(choice), do: choice
  defp keys?(map, allowed), do: Enum.all?(Map.keys(map), &(&1 in allowed))
end
