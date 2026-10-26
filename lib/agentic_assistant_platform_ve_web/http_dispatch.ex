defmodule AgenticAssistantPlatformVeWeb.HttpDispatch do
  @moduledoc "Phoenix 1.8 native matching/pipelines with content-free instrumentation."
  import Plug.Conn

  def call(router, conn) do
    conn = merge_private(conn, [{:phoenix_router, router}, {router, conn.script_name}])
    decoded = Enum.map(conn.path_info, &URI.decode/1)

    case router.__match_route__(conn.method, decoded, conn.host) do
      {metadata, prepare, pipeline, plug_opts} ->
        conn = prepare.(conn, metadata)
        dispatch(conn, router, pipeline, plug_opts)

      :error ->
        raise Phoenix.Router.NoRouteError, conn: conn, router: router
    end
  end

  defp dispatch(%{private: %{phoenix_bypass: {router, pipes}}} = conn, router, pipeline, _) do
    case pipes do
      :current -> pipeline.(conn)
      _ -> Enum.reduce(pipes, conn, fn pipe, acc -> apply(router, pipe, [acc, []]) end)
    end
  end

  defp dispatch(%{private: %{phoenix_bypass: :all}} = conn, _, _, _), do: conn

  defp dispatch(conn, _router, pipeline, {plug, opts}) do
    case pipeline.(conn) do
      %Plug.Conn{halted: true} = halted -> halted
      %Plug.Conn{} = piped -> plug.call(piped, plug.init(opts))
    end
  end
end
