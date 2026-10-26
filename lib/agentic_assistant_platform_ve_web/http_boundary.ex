defmodule AgenticAssistantPlatformVeWeb.HttpBoundary do
  @moduledoc "Owns bounded JSON failure handling before Phoenix RenderErrors can capture a connection."
  import Plug.Conn
  def init(opts), do: opts

  def call(conn, opts) do
    start = System.monotonic_time()
    ref = make_ref()
    metadata = %{method: method(conn.method), telemetry_span_context: ref}

    :telemetry.execute(
      [:agentic_assistant_platform_ve, :http, :start],
      %{system_time: System.system_time()},
      metadata
    )

    result = invoke(conn, Keyword.fetch!(opts, :plug))

    :telemetry.execute(
      [:agentic_assistant_platform_ve, :http, :stop],
      %{duration: System.monotonic_time() - start},
      Map.put(metadata, :status, result.status)
    )

    result
  end

  defp invoke(conn, plug) do
    plug.call(conn, plug.init([]))
  rescue
    e in Plug.Conn.WrapperError -> safe_failure(e.conn, e.kind, e.reason)
    reason -> safe_failure(conn, :error, reason)
  catch
    kind, reason -> safe_failure(conn, kind, reason)
  end

  defp safe_failure(conn, kind, reason) do
    failure(conn, kind, reason)
  rescue
    _ -> %{conn | state: :sent, halted: true}
  catch
    _, _ -> %{conn | state: :sent, halted: true}
  end

  defp failure(%Plug.Conn{state: state} = conn, _, _) when state in [:sent, :chunked, :file],
    do: conn

  defp failure(conn, kind, reason) do
    receive do
      {:plug_conn, :sent} = sent ->
        send(self(), sent)
        %{conn | state: :sent}
    after
      0 ->
        status = status(kind, reason)

        body =
          if String.starts_with?(conn.request_path, "/api/v2/chat/"),
            do: %{error: %{code: code(status)}},
            else: %{errors: %{detail: Plug.Conn.Status.reason_phrase(status)}}

        conn
        |> put_resp_content_type("application/json")
        |> send_resp(status, Jason.encode!(body))
        |> halt()
    end
  end

  defp status(:error, %Phoenix.Router.NoRouteError{}), do: 404
  defp status(:error, %Plug.Parsers.RequestTooLargeError{}), do: 413
  defp status(:error, %Plug.Parsers.UnsupportedMediaTypeError{}), do: 415
  defp status(:error, %Phoenix.NotAcceptableError{}), do: 406
  defp status(:error, %Plug.Parsers.ParseError{}), do: 400
  defp status(:error, %Plug.Conn.InvalidQueryError{}), do: 400
  defp status(_, _), do: 500
  defp code(413), do: "request_too_large"
  defp code(404), do: "not_found"
  defp code(status) when status in [400, 406, 415], do: "invalid_request"
  defp code(_), do: "internal_error"
  defp method(value) when value in ~w(GET HEAD POST OPTIONS), do: value
  defp method(_), do: "OTHER"
end
