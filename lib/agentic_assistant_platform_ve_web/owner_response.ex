defmodule AgenticAssistantPlatformVeWeb.OwnerResponse do
  @moduledoc "Closed owner browser and private JSON denials."
  import Plug.Conn

  def json_request?(conn),
    do:
      get_req_header(conn, "accept") == ["application/json"] or
        (String.starts_with?(conn.request_path, "/owner/stores/") and
           String.contains?(conn.request_path, "/preview/conversations"))

  def error(conn, reason) do
    {status, code} = failure(reason)
    if json_request?(conn), do: json_error(conn, status, code), else: html_error(conn, status)
  end

  defp json_error(conn, status, code) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: %{code: code}}))
    |> halt()
  end

  defp html_error(conn, status) do
    conn
    |> put_resp_content_type("text/html")
    |> send_resp(
      status,
      "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><title>Store unavailable</title><main><h1>Store unavailable</h1><p>This request could not be completed.</p><a href=\"/owner/stores\">Return to stores</a></main></html>"
    )
    |> halt()
  end

  defp failure(:unauthorized), do: {401, "unauthorized"}
  defp failure(:forbidden), do: {403, "forbidden"}
  defp failure(:tenant_inactive), do: {403, "tenant_inactive"}
  defp failure(:not_found), do: {404, "not_found"}
  defp failure(:already_assigned), do: {409, "already_assigned"}
  defp failure(:validation), do: {422, "invalid_fields"}
  defp failure(_), do: {400, "invalid_request"}
end
