defmodule AgenticAssistantPlatformVeWeb.Owner.SessionController do
  use AgenticAssistantPlatformVeWeb, :owner_controller
  alias AgenticAssistantPlatformVe.{Accounts, RateLimit}

  def new(conn, params) do
    render_login(conn, nil, return_path(params["return_to"]))
  end

  def create(conn, _params) do
    params = conn.body_params

    with true <- conn.query_params == %{},
         true <- Map.keys(params) -- ~w(email password _csrf_token return_to) == [],
         email when is_binary(email) and byte_size(email) <= 320 <- params["email"],
         password when is_binary(password) and byte_size(password) <= 512 <- params["password"],
         {:allow, _} <- RateLimit.hit({:owner_login, conn.remote_ip}, 60_000, 20),
         {:ok, owner} <- Accounts.authenticate_user(email, password) do
      Accounts.delete_user_session_token(get_session(conn, :owner_token))
      token = Accounts.generate_user_session_token(owner)
      Plug.CSRFProtection.delete_csrf_token()

      conn
      |> clear_session()
      |> configure_session(renew: true)
      |> put_session(:owner_token, token)
      |> redirect(to: return_path(params["return_to"]))
    else
      {:deny, _} ->
        conn
        |> put_resp_header("retry-after", "60")
        |> put_status(429)
        |> render_login("Too many attempts. Wait a minute, then try again.", "/owner/stores")

      {:error, _} ->
        conn
        |> put_status(401)
        |> render_login("Check your email and password, then try again.", "/owner/stores")

      _ ->
        conn |> put_status(400) |> render_login("Check the form and try again.", "/owner/stores")
    end
  end

  def delete(conn, _) do
    Accounts.delete_user_session_token(get_session(conn, :owner_token))
    Plug.CSRFProtection.delete_csrf_token()
    conn |> clear_session() |> configure_session(renew: true) |> redirect(to: "/owner/login")
  end

  defp render_login(conn, error, return_to),
    do: render(conn, :login, page_title: "Sign in", error: error, return_to: return_to)

  defp return_path("/owner/stores" = path), do: path
  defp return_path(_), do: "/owner/stores"
end
