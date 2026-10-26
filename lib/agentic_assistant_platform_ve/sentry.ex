defmodule AgenticAssistantPlatformVe.Sentry do
  @sensitive_key_fragments ~w(
    authorization bearer cookie password secret token api_key apikey credential
    prompt message content payload raw_payload raw_body request_body response_body
    raw_request raw_response provider_payload provider_request provider_response
    transcript session_token session_cookie payment_proof proof_image capability
  )

  @token_pattern ~r/(aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+|cvc_[A-Za-z0-9_-]{43})/i
  @bearer_pattern ~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i

  def before_send(event), do: scrub(event)

  def scrub(value), do: do_scrub(value)

  defp do_scrub(%Sentry.Event{} = event) do
    %Sentry.Event{
      event
      | breadcrumbs: do_scrub(event.breadcrumbs),
        contexts: do_scrub(event.contexts),
        extra: do_scrub(event.extra),
        request: do_scrub(event.request),
        tags: do_scrub(event.tags),
        user: do_scrub(event.user)
    }
  end

  defp do_scrub(%Sentry.Interfaces.Request{} = request) do
    %Sentry.Interfaces.Request{
      request
      | query_string: do_scrub(request.query_string),
        data: do_scrub(request.data),
        cookies: do_scrub(request.cookies),
        headers: do_scrub(request.headers),
        env: do_scrub(request.env)
    }
  end

  defp do_scrub(%_struct{} = value), do: value

  defp do_scrub(value) when is_map(value) do
    value
    |> Enum.map(fn {key, value} ->
      key_string = to_string(key)

      if sensitive_key?(key_string) do
        {key, "[REDACTED]"}
      else
        {key, do_scrub(value)}
      end
    end)
    |> Map.new()
  end

  defp do_scrub(value) when is_list(value), do: Enum.map(value, &do_scrub/1)

  defp do_scrub(value) when is_binary(value) do
    value
    |> String.replace(@token_pattern, "[REDACTED_TOKEN]")
    |> String.replace(@bearer_pattern, "\\1[REDACTED]")
    |> String.slice(0, 1_000)
  end

  defp do_scrub(value), do: value

  defp sensitive_key?(key) do
    normalized = String.downcase(key)
    Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1))
  end
end
