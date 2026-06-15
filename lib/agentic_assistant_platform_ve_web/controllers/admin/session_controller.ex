defmodule AgenticAssistantPlatformVeWeb.Admin.SessionController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVeWeb.AdminAudit
  alias AgenticAssistantPlatformVeWeb.AdminAuth

  def new(conn, _params) do
    render(conn, :new, page_title: "Admin Login", email: "")
  end

  def create(conn, %{"operator" => %{"email" => email, "password" => password} = params}) do
    case Accounts.authenticate_user(email, password) do
      {:ok, operator} ->
        AdminAudit.record_conn(conn, operator, "admin.login",
          metadata: %{remember_me: remember?(params)}
        )

        AdminAuth.log_in_operator(conn, operator, params)

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Invalid email or password.")
        |> render(:new, page_title: "Admin Login", email: email)
    end
  end

  def create(conn, _params) do
    conn
    |> put_flash(:error, "Invalid email or password.")
    |> render(:new, page_title: "Admin Login", email: "")
  end

  def delete(conn, _params) do
    if operator = conn.assigns[:current_operator] do
      AdminAudit.record_conn(conn, operator, "admin.logout")
    end

    AdminAuth.log_out_operator(conn)
  end

  defp remember?(%{"remember_me" => "true"}), do: true
  defp remember?(_params), do: false
end
