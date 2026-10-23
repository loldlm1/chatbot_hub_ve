defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthLoopback do
  @moduledoc "Local-only official OAuth callback; never serves assistant content."
  import Plug.Conn
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Registration
  @listener __MODULE__.Listener

  def init(opts), do: opts

  def children do
    case Application.get_env(:agentic_assistant_platform_ve, :oauth_loopback_port) do
      port when is_integer(port) and port in 1024..65535 ->
        [
          Supervisor.child_spec(
            {Bandit,
             plug: __MODULE__,
             ip: {127, 0, 0, 1},
             port: port,
             startup_log: false,
             thousand_island_options: [
               num_acceptors: 2,
               num_connections: 8,
               supervisor_options: [name: @listener]
             ]},
            id: @listener
          )
        ]

      _ ->
        []
    end
  end

  def callback_uri do
    port = Application.get_env(:agentic_assistant_platform_ve, :oauth_loopback_port)

    if Process.whereis(@listener) && is_integer(port) && port in 1024..65535,
      do: {:ok, "http://127.0.0.1:#{port}/auth/callback"},
      else: {:error, :oauth_loopback_unavailable}
  end

  def call(conn, opts) do
    conn =
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
      |> put_resp_header("content-security-policy", "default-src 'none'; frame-ancestors 'none'")

    if conn.method == "GET" and conn.request_path == "/auth/callback" and conn.host == "127.0.0.1" and
         conn.remote_ip == {127, 0, 0, 1} and byte_size(conn.query_string) <= 16_384 do
      conn = fetch_query_params(conn)
      # The state capability rechecks the initiating persisted owner session.
      # This separate loopback listener does not receive the platform session cookie.
      case Registration.complete(
             conn.query_params,
             Keyword.get(
               opts,
               :client,
               AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthHTTP
             )
           ) do
        {:ok, _} ->
          send_resp(
            conn,
            200,
            "OpenAI connected. Inference proof is still required. Return to the owner panel."
          )

        {:error, _} ->
          send_resp(
            conn,
            400,
            "OpenAI connection could not be verified. Start a new sign-in from the owner panel."
          )
      end
    else
      send_resp(conn, 404, "Not found")
    end
  rescue
    _ -> send_resp(conn, 400, "Invalid OAuth callback")
  end
end
