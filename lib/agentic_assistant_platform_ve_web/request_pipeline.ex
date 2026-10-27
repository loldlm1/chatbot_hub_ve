defmodule AgenticAssistantPlatformVeWeb.RequestPipeline do
  @moduledoc false
  use Plug.Builder
  plug Plug.RequestId
  plug AgenticAssistantPlatformVeWeb.Plugs.DebugSession
  plug AgenticAssistantPlatformVeWeb.Plugs.WidgetAssets
  plug AgenticAssistantPlatformVeWeb.Plugs.OwnerAssets
  plug :parse
  plug Plug.Head
  plug AgenticAssistantPlatformVeWeb.Router

  defp parse(conn, _) do
    cond do
      String.starts_with?(conn.request_path, "/api/v2/chat/") ->
        conn |> AgenticAssistantPlatformVeWeb.Plugs.ChatPreflight.negotiate_cors() |> parse_chat()

      String.starts_with?(conn.request_path, "/owner/") ->
        parse_owner(conn)

      true ->
        opts =
          Plug.Parsers.init(parsers: [:json], pass: ["*/*"], json_decoder: Phoenix.json_library())

        Plug.Parsers.call(conn, opts)
    end
  end

  defp parse_owner(conn) do
    case Plug.Conn.read_body(conn, length: 16_384, read_length: 16_384, read_timeout: 5_000) do
      {:ok, body, conn} ->
        conn = Plug.Conn.put_private(conn, :bounded_owner_body, body)

        opts =
          Plug.Parsers.init(
            parsers: [:urlencoded, :json],
            pass: [],
            json_decoder: Phoenix.json_library(),
            length: 16_384,
            body_reader: {__MODULE__, :read_owner_cached, []}
          )

        Plug.Parsers.call(conn, opts)

      {:more, _, conn} ->
        Plug.Conn.WrapperError.reraise(conn, :error, %Plug.Parsers.RequestTooLargeError{}, [])

      {:error, _} ->
        raise Plug.Parsers.ParseError, exception: %ArgumentError{message: "Invalid body"}
    end
  end

  @doc false
  def read_owner_cached(conn, _opts),
    do:
      {:ok, conn.private.bounded_owner_body,
       %{conn | private: Map.delete(conn.private, :bounded_owner_body)}}

  defp parse_chat(conn) do
    # Read ALL media types/methods first; native parser pass-through must not
    # bypass the cap. A cached reader then keeps native JSON/query semantics.
    case Plug.Conn.read_body(conn, length: 16_384, read_length: 16_384, read_timeout: 5_000) do
      {:ok, body, conn} ->
        parse_bounded(conn, body)

      {:more, _, conn} ->
        Plug.Conn.WrapperError.reraise(conn, :error, %Plug.Parsers.RequestTooLargeError{}, [])

      {:error, _} ->
        raise Plug.Parsers.ParseError, exception: %ArgumentError{message: "Invalid body"}
    end
  end

  defp parse_bounded(conn, body) do
    try do
      media = Plug.Conn.get_req_header(conn, "content-type")

      if body != "" and not json_media?(media),
        do: raise(Plug.Parsers.UnsupportedMediaTypeError, media_type: "unsupported")

      conn = Plug.Conn.put_private(conn, :bounded_chat_body, body)

      opts =
        Plug.Parsers.init(
          parsers: [:json],
          pass: [],
          json_decoder: Phoenix.json_library(),
          length: 16_384,
          body_reader: {__MODULE__, :read_cached, []}
        )

      Plug.Parsers.call(conn, opts)
    rescue
      reason -> Plug.Conn.WrapperError.reraise(conn, :error, reason, __STACKTRACE__)
    end
  end

  @doc false
  def read_cached(conn, _opts),
    do:
      {:ok, conn.private.bounded_chat_body,
       %{conn | private: Map.delete(conn.private, :bounded_chat_body)}}

  defp json_media?([value]),
    do:
      value |> String.split(";", parts: 2) |> hd() |> String.trim() |> String.downcase() ==
        "application/json"

  defp json_media?(_), do: false
end
