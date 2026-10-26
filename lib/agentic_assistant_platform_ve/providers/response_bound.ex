defmodule AgenticAssistantPlatformVe.Providers.ResponseBound do
  @moduledoc "Bounds response accumulation before native provider decoding."

  alias AgenticAssistantPlatformVe.Providers.ReqLLMTransport.DispatchError
  alias AgenticAssistantPlatformVe.Providers.Cooldown

  @private :assistant_response_bound
  @max_bytes 262_144

  def limit(opts) do
    case opts[:max_response_bytes] do
      value when is_integer(value) and value > 0 -> min(value, @max_bytes)
      _ -> @max_bytes
    end
  end

  def collect(request, limit) do
    request
    |> Req.Request.put_private(@private, %{bytes: 0, exceeded: false})
    |> Req.merge(
      into: fn {:data, chunk}, {req, resp} ->
        state = Req.Request.get_private(req, @private)
        bytes = state.bytes + byte_size(chunk)

        if bytes > limit do
          req = Req.Request.put_private(req, @private, %{bytes: state.bytes, exceeded: true})
          {:halt, {req, %{resp | body: ""}}}
        else
          req = Req.Request.put_private(req, @private, %{state | bytes: bytes})
          {:cont, {req, %{resp | body: [resp.body || "", chunk]}}}
        end
      end
    )
  end

  def finish({req, response}) do
    case Req.Request.get_private(req, @private) do
      %{exceeded: true} -> {req, %DispatchError{reason: :output_limit}}
      _ -> finish_response(req, response)
    end
  end

  def observe_headers(429, headers, callback) when is_function(callback, 1),
    do: callback.(Cooldown.retry_after(headers))

  def observe_headers(_status, _headers, _callback), do: :ok

  defp finish_response(req, %Req.Response{} = response),
    do: {req, %{response | body: IO.iodata_to_binary(response.body || "")}}

  defp finish_response(req, error), do: {req, error}
end
