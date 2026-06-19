defmodule AgenticAssistantPlatformVeWeb.Plugs.IntegrationAuth do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVeWeb.Api.V1.Integrations.ErrorHelpers

  def init(opts), do: opts

  def call(conn, opts) do
    required_scopes = Keyword.get(opts, :scopes, [])
    error_helper = Keyword.get(opts, :error_helper, ErrorHelpers)

    with {:ok, raw_token} <- bearer_token(conn),
         {:ok, %{api_key: api_key, scope: scope}} <-
           ApiKeys.verify_token(raw_token, "integration", required_scopes) do
      conn
      |> assign(:tenant_scope, scope)
      |> assign(:integration_api_key, api_key)
    else
      {:error, :insufficient_scope} ->
        error_helper.send_error(conn, 403, "insufficient_scope", "Forbidden")

      {:error, :tenant_inactive} ->
        error_helper.send_error(conn, 403, "forbidden", "Forbidden")

      {:error, _reason} ->
        error_helper.send_error(conn, 401, "unauthorized", "Unauthorized")
    end
  end

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when token != "" -> {:ok, token}
      ["bearer " <> token] when token != "" -> {:ok, token}
      _other -> {:error, :missing_authorization}
    end
  end
end
