defmodule AgenticAssistantPlatformVeWeb.AdminAuth do
  use AgenticAssistantPlatformVeWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Accounts.User

  @session_key :operator_token
  @remember_me_cookie "_agentic_assistant_platform_ve_admin_remember_me"
  @remember_me_options [sign: true, max_age: 60 * 60 * 24 * 14, same_site: "Lax"]

  def log_in_operator(conn, operator, params \\ %{}) do
    return_to = get_session(conn, :operator_return_to)
    token = Accounts.generate_user_session_token(operator)
    {:ok, _operator} = Accounts.touch_last_login(operator)

    conn
    |> renew_session()
    |> put_token_in_session(token)
    |> maybe_write_remember_me_cookie(token, params)
    |> redirect(to: return_to || ~p"/admin")
  end

  def log_out_operator(conn) do
    token = get_session(conn, @session_key)
    token && Accounts.delete_user_session_token(token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      AgenticAssistantPlatformVeWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> delete_resp_cookie(@remember_me_cookie)
    |> redirect(to: ~p"/admin/login")
  end

  def fetch_current_operator(conn, _opts) do
    {token, conn} = ensure_operator_token(conn)
    operator = token && Accounts.get_user_by_session_token(token)
    assign(conn, :current_operator, operator)
  end

  def require_owner_operator(conn, _opts) do
    if owner_operator?(conn.assigns[:current_operator]) do
      conn
    else
      conn
      |> put_flash(:error, "You must log in to access admin operations.")
      |> maybe_store_return_to()
      |> redirect(to: ~p"/admin/login")
      |> halt()
    end
  end

  def redirect_if_owner_is_authenticated(conn, _opts) do
    if owner_operator?(conn.assigns[:current_operator]) do
      conn
      |> redirect(to: ~p"/admin")
      |> halt()
    else
      conn
    end
  end

  def on_mount(:ensure_owner, _params, session, socket) do
    socket
    |> Phoenix.Component.assign_new(:current_operator, fn ->
      if token = session["operator_token"], do: Accounts.get_user_by_session_token(token)
    end)
    |> case do
      %{assigns: %{current_operator: operator}} = socket ->
        if owner_operator?(operator) do
          {:cont,
           socket
           |> Phoenix.Component.assign(:current_path, "/admin")
           |> Phoenix.LiveView.attach_hook(
             :admin_shell_current_path,
             :handle_params,
             fn params, uri, socket ->
               case authorize_live_owner(session["operator_token"], socket) do
                 {:cont, socket} -> assign_admin_path(params, uri, socket)
                 result -> result
               end
             end
           )
           |> Phoenix.LiveView.attach_hook(
             :admin_owner_authority,
             :handle_event,
             fn _event, _params, socket ->
               authorize_live_owner(session["operator_token"], socket)
             end
           )}
        else
          {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/admin/login")}
        end

      socket ->
        {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/admin/login")}
    end
  end

  # Keep the token in the server hook closure, outside browser assigns.
  defp authorize_live_owner(token, socket) do
    operator = token && Accounts.get_user_by_session_token(token)

    if owner_operator?(operator) do
      {:cont, Phoenix.Component.assign(socket, :current_operator, operator)}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/admin/login")}
    end
  end

  defp owner_operator?(%User{} = operator), do: User.active_owner?(operator)
  defp owner_operator?(_operator), do: false

  defp assign_admin_path(_params, uri, socket) do
    {:cont, Phoenix.Component.assign(socket, :current_path, URI.parse(uri).path || "/admin")}
  end

  defp ensure_operator_token(conn) do
    if token = get_session(conn, @session_key) do
      {token, conn}
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      if token = conn.cookies[@remember_me_cookie] do
        {token, put_token_in_session(conn, token)}
      else
        {nil, conn}
      end
    end
  end

  defp put_token_in_session(conn, token) do
    live_socket_id =
      "admin_sessions:#{Base.url_encode64(:crypto.hash(:sha256, token), padding: false)}"

    conn
    |> put_session(@session_key, token)
    |> put_session(:live_socket_id, live_socket_id)
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}) do
    put_resp_cookie(conn, @remember_me_cookie, token, @remember_me_options)
  end

  defp maybe_write_remember_me_cookie(conn, _token, _params), do: conn

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :operator_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn

  defp renew_session(conn) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
  end
end
