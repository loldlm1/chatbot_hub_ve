defmodule AgenticAssistantPlatformVe.Providers.OAuthClient do
  @moduledoc false
  @callback refresh(map(), keyword()) :: {:ok, map()} | {:error, atom()}
end

defmodule AgenticAssistantPlatformVe.Providers.RefreshHTTP do
  @moduledoc false

  def run(request) do
    %{ref: ref, deadline: deadline, guard: guard} = request.private[__MODULE__]

    if System.monotonic_time(:millisecond) < deadline and guard.() == :ok and
         System.monotonic_time(:millisecond) < deadline do
      Process.put(ref, %{dispatched: true})
      Req.Finch.run(%{request | into: &collect/2})
    else
      {request, %Req.TransportError{reason: :timeout}}
    end
  end

  defp collect({:data, data}, {request, response}) do
    if byte_size(response.body) + byte_size(data) <= 65_536 do
      {:cont, {request, %{response | body: response.body <> data}}}
    else
      throw(:refresh_response_limit)
    end
  end

  # Run after Req's decompression and JSON decoder. Keep only a closed error code,
  # never the provider body, description, headers or exception term.
  def observe({request, response}) do
    %{ref: ref} = request.private[__MODULE__]
    supported? = Req.Response.get_header(response, "content-encoding") == []

    Process.put(ref, %{
      dispatched: true,
      supported_body: supported?,
      code: if(supported?, do: error_code(response.body))
    })

    {request, response}
  end

  defp error_code(body) when is_binary(body) and byte_size(body) <= 32_768 do
    case Jason.decode(body) do
      {:ok, body} -> error_code(body)
      _ -> nil
    end
  end

  defp error_code(%{"error" => %{"code" => code}}), do: bounded_code(code)
  defp error_code(%{"error" => code}), do: bounded_code(code)
  defp error_code(_), do: nil

  defp bounded_code(code) when code in ["invalid_grant", "invalid_token", "token_revoked"],
    do: :invalid_grant

  defp bounded_code(_), do: nil
end

defmodule AgenticAssistantPlatformVe.Providers.ReqLLMOAuthClient do
  @moduledoc "Bounded released refresh callback; never uses the file-managed OAuth resolver."
  @behaviour AgenticAssistantPlatformVe.Providers.OAuthClient
  alias AgenticAssistantPlatformVe.Providers.RefreshHTTP

  @impl true
  def refresh(credentials, opts) do
    if valid_http_options?(opts[:oauth_http_options] || []) do
      do_refresh(credentials, opts)
    else
      {:error, :not_dispatched}
    end
  end

  defp do_refresh(credentials, opts) do
    ref = make_ref()
    Process.put(ref, %{dispatched: false})

    try do
      remaining = max(1, opts[:deadline] - System.monotonic_time(:millisecond))

      plugin = fn request ->
        private = %{ref: ref, deadline: opts[:deadline], guard: opts[:guard]}

        request
        |> Req.Request.put_private(RefreshHTTP, private)
        |> Map.put(:adapter, RefreshHTTP)
        |> Req.Request.append_response_steps(refresh_observation: &RefreshHTTP.observe/1)
      end

      http_options =
        Keyword.merge(opts[:oauth_http_options] || [],
          retry: false,
          max_retries: 0,
          redirect: false,
          http_errors: :return,
          finch: [
            pool_timeout: remaining,
            receive_timeout: remaining,
            request_timeout: remaining,
            protocols: [:http1],
            conn_opts: [transport_opts: [timeout: min(remaining, 1_500)]]
          ],
          plugins: [plugin]
        )

      result =
        ReqLLM.Providers.OpenAICodex.refresh_oauth_credentials(
          %{refresh: credentials["refresh_token"]},
          oauth_http_options: http_options
        )

      case {result, Process.get(ref)} do
        {{:ok, refreshed}, %{dispatched: true, supported_body: true}} -> {:ok, refreshed}
        {_, %{code: :invalid_grant}} -> {:error, :invalid_grant}
        {_, %{dispatched: false}} -> {:error, :not_dispatched}
        _ -> {:error, :refresh_uncertain}
      end
    rescue
      _ -> {:error, :refresh_uncertain}
    catch
      _, _ -> {:error, :refresh_uncertain}
    after
      Process.delete(ref)
    end
  end

  # The released client owns its endpoint. Only a bounded loopback endpoint is
  # accepted for native HTTP fixtures; transport/plugin options cannot replace
  # the last-wire guard, retry policy, decoder or response observer.
  defp valid_http_options?([]), do: true

  defp valid_http_options?(url: url) when is_binary(url) do
    case URI.parse(url) do
      %URI{
        scheme: "http",
        host: "127.0.0.1",
        port: port,
        path: "/oauth/token",
        userinfo: nil,
        query: nil,
        fragment: nil
      }
      when port in 1..65_535 ->
        true

      _ ->
        false
    end
  end

  defp valid_http_options?(_), do: false
end
