defmodule AgenticAssistantPlatformVeWeb.AdminAudit do
  import Plug.Conn

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  def record_conn(conn, %User{} = operator, action, opts \\ []) do
    Audit.record(
      operator,
      action,
      opts
      |> Keyword.put_new(:ip, remote_ip(conn))
      |> Keyword.put_new(:user_agent, get_req_header(conn, "user-agent") |> List.first())
    )
  end

  def record_socket(socket, action, opts \\ []) do
    operator = socket.assigns.current_operator
    Audit.record(operator, action, opts)
  end

  def tenant_opt(%Tenant{id: tenant_id}), do: [tenant_id: tenant_id]
  def tenant_opt(%Scope{tenant_id: tenant_id}), do: [tenant_id: tenant_id]
  def tenant_opt(_value), do: []

  defp remote_ip(%Plug.Conn{remote_ip: remote_ip}) do
    remote_ip
    |> :inet.ntoa()
    |> to_string()
  end
end
