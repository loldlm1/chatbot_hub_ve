defmodule ChatbotHubVe.LLM.ProviderCorrelation do
  @moduledoc """
  Builds safe provider-correlation metadata for LLM attempts.

  The returned keys intentionally avoid words such as request, response, prompt,
  content, message, and token so they survive the attempt metadata scrubber.
  """

  @id_headers ~w(
    x-request-id
    request-id
    x-correlation-id
    x-trace-id
    x-amzn-requestid
    x-generation-id
    cf-ray
  )

  @rate_limit_prefixes ~w(x-ratelimit- ratelimit-)
  @retry_after_headers ~w(retry-after x-ratelimit-reset-ms x-ratelimit-reset)

  def success(provider, body, %Req.Response{} = http_response, started_at, elapsed_ms) do
    provider
    |> base(started_at, elapsed_ms)
    |> Map.put("http_status", http_response.status)
    |> Map.put("received", true)
    |> maybe_put("body_id", body_id(body))
    |> maybe_put("generation_id", generation_id(body, http_response))
    |> maybe_put("id_headers", selected_headers(http_response, @id_headers))
    |> maybe_put("rate_limits", prefixed_headers(http_response, @rate_limit_prefixes))
    |> maybe_put("time_info", safe_map(map_value(body, "time_info")))
    |> wrap()
  end

  def http_error(provider, status, body, %Req.Response{} = http_response, started_at, elapsed_ms) do
    metadata =
      provider
      |> base(started_at, elapsed_ms)
      |> Map.put("http_status", status)
      |> Map.put("received", true)
      |> maybe_put("body_id", body_id(body))
      |> maybe_put("generation_id", generation_id(body, http_response))
      |> maybe_put("id_headers", selected_headers(http_response, @id_headers))
      |> maybe_put("rate_limits", prefixed_headers(http_response, @rate_limit_prefixes))
      |> wrap()

    merge_metadata(metadata, provider_retry(status, http_response))
  end

  def transport_error(provider, reason, configured_timeout_ms, started_at, elapsed_ms) do
    provider
    |> base(started_at, elapsed_ms)
    |> Map.put("received", false)
    |> maybe_put("transport_reason", reason && to_string(reason))
    |> maybe_put("configured_timeout_ms", configured_timeout_ms)
    |> wrap()
  end

  def pacing(wait_ms, min_gap_ms, key) do
    %{
      "provider_pacing" =>
        %{
          "wait_ms" => normalize_integer(wait_ms),
          "min_gap_ms" => normalize_integer(min_gap_ms),
          "key" => safe_string(key, 160)
        }
        |> compact()
    }
  end

  def provider_retry(status, %Req.Response{} = http_response) do
    with status when status in [429, 503] <- status,
         %{} = retry <- retry_after_hint(http_response) do
      %{"provider_retry" => retry}
    else
      _other -> %{}
    end
  end

  def cooldown(cooldown_ms, source, retry_after_ms) do
    retry =
      %{
        "cooldown_ms" => normalize_integer(cooldown_ms),
        "source" => safe_string(source || "fallback", 80),
        "retry_after_ms" => normalize_integer(retry_after_ms)
      }
      |> compact()

    if map_size(retry) > 0, do: %{"provider_retry" => retry}, else: %{}
  end

  def merge_metadata(target, extra) when is_map(target) and is_map(extra) do
    Map.merge(target, extra, fn
      "provider_correlation", old, new when is_map(old) and is_map(new) -> Map.merge(old, new)
      "provider_pacing", old, new when is_map(old) and is_map(new) -> Map.merge(old, new)
      "provider_retry", old, new when is_map(old) and is_map(new) -> Map.merge(old, new)
      _key, _old, new -> new
    end)
  end

  def merge_metadata(target, _extra) when is_map(target), do: target
  def merge_metadata(_target, extra) when is_map(extra), do: extra

  defp base(provider, started_at, elapsed_ms) do
    ended_at = DateTime.utc_now(:millisecond)

    %{
      "provider" => safe_string(provider, 80),
      "hub_started_at" => iso8601(started_at),
      "hub_ended_at" => DateTime.to_iso8601(ended_at),
      "hub_elapsed_ms" => normalize_integer(elapsed_ms)
    }
  end

  defp body_id(%{"id" => id}) when is_binary(id), do: safe_string(id, 160)
  defp body_id(_body), do: nil

  defp generation_id(body, %Req.Response{} = http_response) when is_map(body) do
    header_value = first_header(http_response, "x-generation-id")

    cond do
      is_binary(header_value) and header_value != "" ->
        safe_string(header_value, 160)

      is_binary(body["generation_id"]) and body["generation_id"] != "" ->
        safe_string(body["generation_id"], 160)

      is_binary(body["id"]) and body["id"] != "" ->
        safe_string(body["id"], 160)

      true ->
        nil
    end
  end

  defp generation_id(_body, %Req.Response{} = http_response) do
    case first_header(http_response, "x-generation-id") do
      value when is_binary(value) and value != "" -> safe_string(value, 160)
      _other -> nil
    end
  end

  defp map_value(map, key) when is_map(map), do: Map.get(map, key)
  defp map_value(_value, _key), do: nil

  defp selected_headers(%Req.Response{} = http_response, names) do
    names
    |> Enum.flat_map(fn name ->
      http_response
      |> header_values(name)
      |> Enum.map(&%{"name" => name, "value" => safe_string(&1, 160)})
    end)
    |> Enum.reject(&blank?(&1["value"]))
  end

  defp prefixed_headers(%Req.Response{} = http_response, prefixes) do
    http_response.headers
    |> Enum.flat_map(fn {name, values} ->
      normalized_name = String.downcase(to_string(name))

      if Enum.any?(prefixes, &String.starts_with?(normalized_name, &1)) do
        values
        |> List.wrap()
        |> Enum.map(&%{"name" => normalized_name, "value" => safe_string(&1, 160)})
      else
        []
      end
    end)
    |> Enum.reject(&blank?(&1["value"]))
  end

  defp first_header(%Req.Response{} = http_response, name) do
    http_response
    |> header_values(name)
    |> List.first()
  end

  defp header_values(%Req.Response{} = http_response, name) do
    case Req.Response.get_header(http_response, name) do
      values when is_list(values) -> values
      value when is_binary(value) -> [value]
      _other -> []
    end
  end

  defp retry_after_hint(%Req.Response{} = http_response) do
    @retry_after_headers
    |> Enum.find_value(fn name ->
      http_response
      |> header_values(name)
      |> Enum.find_value(&retry_after_header_ms(name, &1))
    end)
  end

  defp retry_after_header_ms("retry-after", value) when is_binary(value) do
    value = String.trim(value)

    cond do
      value == "" ->
        nil

      Regex.match?(~r/^\d+$/, value) ->
        %{
          "retry_after_ms" => value |> String.to_integer() |> Kernel.*(1_000),
          "source" => "retry-after"
        }

      true ->
        retry_after_http_date_ms(value)
    end
  end

  defp retry_after_header_ms("x-ratelimit-reset-ms", value) when is_binary(value) do
    value = String.trim(value)

    with true <- Regex.match?(~r/^\d+$/, value),
         {integer, ""} <- Integer.parse(value),
         ms when is_integer(ms) and ms > 0 <- reset_epoch_or_relative_ms(integer, :millisecond) do
      %{"retry_after_ms" => ms, "source" => "x-ratelimit-reset-ms"}
    else
      _other -> nil
    end
  end

  defp retry_after_header_ms("x-ratelimit-reset", value) when is_binary(value) do
    value = String.trim(value)

    with true <- Regex.match?(~r/^\d+$/, value),
         {integer, ""} <- Integer.parse(value),
         ms when is_integer(ms) and ms > 0 <- reset_epoch_or_relative_ms(integer, :second) do
      %{"retry_after_ms" => ms, "source" => "x-ratelimit-reset"}
    else
      _other -> nil
    end
  end

  defp retry_after_header_ms(_name, _value), do: nil

  defp retry_after_http_date_ms(value) do
    with {{year, month, day}, {hour, minute, second}} <-
           :httpd_util.convert_request_date(String.to_charlist(value)),
         {:ok, naive} <- NaiveDateTime.new(year, month, day, hour, minute, second),
         {:ok, datetime} <- DateTime.from_naive(naive, "Etc/UTC"),
         ms when ms > 0 <- DateTime.diff(datetime, DateTime.utc_now(:second), :millisecond) do
      %{"retry_after_ms" => ms, "source" => "retry-after-date"}
    else
      _other -> nil
    end
  rescue
    _error -> nil
  end

  defp reset_epoch_or_relative_ms(value, :millisecond) do
    now = System.system_time(:millisecond)
    epoch_threshold = 1_000_000_000_000

    if value > epoch_threshold, do: value - now, else: value
  end

  defp reset_epoch_or_relative_ms(value, :second) do
    now = System.system_time(:second)
    epoch_threshold = 2_000_000_000

    seconds = if value > epoch_threshold, do: value - now, else: value
    seconds * 1_000
  end

  defp safe_map(value) when is_map(value) do
    value
    |> Enum.map(fn {key, value} -> {safe_string(key, 80), safe_value(value)} end)
    |> Map.new()
    |> compact()
  end

  defp safe_map(_value), do: nil

  defp safe_value(value) when is_binary(value), do: safe_string(value, 160)
  defp safe_value(value) when is_integer(value) or is_float(value) or is_boolean(value), do: value
  defp safe_value(nil), do: nil
  defp safe_value(value), do: value |> inspect() |> safe_string(160)

  defp safe_string(value, max) do
    value
    |> to_string()
    |> String.slice(0, max)
  end

  defp normalize_integer(value) when is_integer(value) and value >= 0, do: value
  defp normalize_integer(_value), do: nil

  defp maybe_put(map, _key, value) when value in [nil, "", []], do: map
  defp maybe_put(map, _key, value) when is_map(value) and map_size(value) == 0, do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp wrap(map), do: %{"provider_correlation" => compact(map)}

  defp compact(map) when is_map(map) do
    map
    |> Enum.reject(fn {_key, value} -> blank?(value) end)
    |> Map.new()
  end

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?([]), do: true
  defp blank?(%{}), do: true
  defp blank?(_value), do: false

  defp iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp iso8601(_value), do: nil
end
