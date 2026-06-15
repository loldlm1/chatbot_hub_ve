defmodule AgenticAssistantPlatformVe.LLM.ProviderResponseDiagnostics do
  @moduledoc """
  Safe diagnostics for provider responses that were received but could not be
  normalized into the platform response contract.
  """

  alias AgenticAssistantPlatformVe.LLM.ProviderCorrelation
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.StrictSchemaFailure
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputContract

  def success_parse_error_metadata(
        provider,
        reason,
        body,
        %Req.Response{} = response,
        %Request{} = request,
        wall_started_at,
        elapsed_ms
      ) do
    metadata =
      %{
        "provider" => provider,
        "request_phase" => "success_response_parse",
        "response_parse_error" => safe_reason(reason),
        "finish_reason" => get_in(body, ["choices", Access.at(0), "finish_reason"]),
        "wall_elapsed_ms" => elapsed_ms,
        "provider_elapsed_ms" => selected_provider_elapsed_ms(body)
      }
      |> Map.merge(response_shape_metadata(body))
      |> Map.merge(usage_shape(body, elapsed_ms))
      |> maybe_put_contract_failure(request, reason)
      |> maybe_put_strict_schema_failure()
      |> ProviderCorrelation.merge_metadata(
        ProviderCorrelation.success(provider, body, response, wall_started_at, elapsed_ms)
      )

    Enum.reject(metadata, fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  def response_shape_metadata(%{} = body), do: response_shape(body)
  def response_shape_metadata(_body), do: %{"response_body_type" => "non_object"}

  defp maybe_put_contract_failure(metadata, %Request{} = request, reason) do
    if structured_request?(request) and reason in [:missing_content, :invalid_response] do
      Map.put(metadata, "contract_failure", structured_contract_failure(metadata))
    else
      metadata
    end
  end

  defp structured_contract_failure(%{"finish_reason" => "length"}),
    do: "structured_output_truncated_no_content"

  defp structured_contract_failure(_metadata), do: "missing_message_content"

  defp maybe_put_strict_schema_failure(%{"contract_failure" => _failure} = metadata) do
    case StrictSchemaFailure.classify(metadata) do
      nil -> metadata
      category -> Map.put(metadata, "strict_schema_failure_category", category)
    end
  end

  defp maybe_put_strict_schema_failure(metadata), do: metadata

  defp structured_request?(%Request{} = request) do
    StructuredOutputContract.structured_response_format?(request.metadata["response_format"])
  end

  defp response_shape(%{} = body) do
    message = get_in(body, ["choices", Access.at(0), "message"])
    content = if is_map(message), do: message["content"], else: nil
    reasoning = if is_map(message), do: message["reasoning"], else: nil
    reasoning_details = if is_map(message), do: message["reasoning_details"], else: nil
    refusal = if is_map(message), do: message["refusal"], else: nil

    %{
      "response_top_level_keys" => safe_keys(body),
      "response_provider" => safe_string(body["provider"]),
      "response_model" => safe_string(body["model"]),
      "openrouter" => safe_openrouter_metadata(body),
      "choice_count" => body |> Map.get("choices", []) |> list_count(),
      "message_keys" => safe_keys(message),
      "message_content_type" => content_type(content),
      "message_content_length" => content_length(content),
      "message_reasoning_type" => content_type(reasoning),
      "message_reasoning_length" => content_length(reasoning),
      "message_reasoning_details_count" => list_count(reasoning_details),
      "message_refusal_present" => present?(refusal)
    }
  end

  defp usage_shape(%{"usage" => usage}, elapsed_ms) when is_map(usage) do
    output_tokens = usage["completion_tokens"] || usage["output_tokens"]

    %{
      "provider_usage_input_tokens" => usage["prompt_tokens"] || usage["input_tokens"],
      "provider_usage_output_tokens" => output_tokens,
      "provider_usage_total_tokens" => usage["total_tokens"],
      "output_tokens_per_second" => tokens_per_second(output_tokens, elapsed_ms)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp usage_shape(_body, _elapsed_ms), do: %{}

  defp selected_provider_elapsed_ms(%{} = body) do
    body
    |> provider_response_rows()
    |> selected_provider_response_row()
    |> case do
      %{"latency" => latency} -> normalize_ms(latency)
      _other -> body |> get_in(["openrouter_metadata", "provider", "latency"]) |> normalize_ms()
    end
  end

  defp selected_provider_elapsed_ms(_body), do: nil

  defp selected_provider_response_row(rows) when is_list(rows) do
    Enum.find(rows, &successful_provider_response?/1) || List.first(rows)
  end

  defp successful_provider_response?(%{"status" => status}) do
    case status_integer(status) do
      status when is_integer(status) and status >= 200 and status < 300 -> true
      _status -> false
    end
  end

  defp successful_provider_response?(_row), do: false

  defp tokens_per_second(tokens, elapsed_ms) when is_integer(tokens) and tokens > 0 do
    case normalize_ms(elapsed_ms) do
      ms when is_integer(ms) and ms > 0 -> Float.round(tokens * 1_000 / ms, 2)
      _value -> nil
    end
  end

  defp tokens_per_second(_tokens, _elapsed_ms), do: nil

  defp normalize_ms(value) when is_integer(value) and value >= 0, do: value
  defp normalize_ms(value) when is_float(value) and value >= 0, do: round(value)

  defp normalize_ms(value) when is_binary(value) do
    case Float.parse(value) do
      {number, ""} when number >= 0 -> round(number)
      _other -> nil
    end
  end

  defp normalize_ms(_value), do: nil

  defp status_integer(value) when is_integer(value), do: value

  defp status_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp status_integer(_value), do: nil

  defp safe_keys(%{} = map) do
    map
    |> Map.keys()
    |> Enum.map(&to_string/1)
    |> Enum.sort()
    |> Enum.take(20)
  end

  defp safe_keys(_value), do: []

  defp list_count(value) when is_list(value), do: length(value)
  defp list_count(_value), do: 0

  defp content_type(content) when is_binary(content), do: "string"
  defp content_type(content) when is_list(content), do: "list"
  defp content_type(nil), do: nil
  defp content_type(_content), do: "other"

  defp content_length(content) when is_binary(content), do: String.length(content)
  defp content_length(content) when is_list(content), do: length(content)
  defp content_length(_content), do: nil

  defp present?(value) when value in [nil, "", [], %{}], do: false
  defp present?(_value), do: true

  defp safe_string(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp safe_string(_value), do: nil

  defp safe_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_reason(reason) when is_binary(reason), do: String.slice(reason, 0, 120)
  defp safe_reason(reason), do: reason |> inspect() |> String.slice(0, 120)

  defp safe_openrouter_metadata(%{} = body) do
    providers =
      body
      |> provider_response_rows()
      |> case do
        [] -> selected_provider_rows(body)
        rows -> rows
      end

    case providers do
      [] -> nil
      providers -> %{"providers" => providers}
    end
  end

  defp provider_response_rows(%{"provider_responses" => responses}) when is_list(responses) do
    responses
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn response ->
      response
      |> Map.take(["endpoint_id", "id", "latency", "model_permaslug", "provider_name", "status"])
      |> Map.new(fn {key, value} -> {to_string(key), safe_metadata_value(value)} end)
    end)
    |> Enum.take(8)
  end

  defp provider_response_rows(_body), do: []

  defp selected_provider_rows(%{} = body) do
    selected =
      body
      |> get_in(["openrouter_metadata", "endpoints", "available"])
      |> selected_endpoint()

    provider_name = body["provider"] || selected["provider"]
    model = selected["model"] || body["model"]

    if is_binary(provider_name) and provider_name != "" do
      [
        %{
          "provider_name" => safe_metadata_value(provider_name),
          "model_permaslug" => safe_metadata_value(model),
          "status" => 200
        }
      ]
    else
      []
    end
  end

  defp selected_endpoint(endpoints) when is_list(endpoints) do
    Enum.find(endpoints, %{}, fn
      %{"selected" => true} -> true
      _other -> false
    end)
  end

  defp selected_endpoint(_endpoints), do: %{}

  defp safe_metadata_value(value) when is_binary(value), do: String.slice(value, 0, 160)

  defp safe_metadata_value(value) when is_number(value) or is_boolean(value) or is_nil(value),
    do: value

  defp safe_metadata_value(value), do: value |> inspect() |> String.slice(0, 160)
end
