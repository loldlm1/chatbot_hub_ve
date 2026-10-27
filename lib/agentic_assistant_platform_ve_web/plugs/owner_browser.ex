defmodule AgenticAssistantPlatformVeWeb.Plugs.OwnerBrowser do
  @moduledoc "Isolated encrypted owner sessions and browser request protections."
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _) do
    secure =
      Application.get_env(:agentic_assistant_platform_ve, :owner_console, [])
      |> Keyword.get(:secure_cookies, true)

    session =
      Plug.Session.init(
        store: :cookie,
        key: "_aapv_owner",
        signing_salt: "owner-sign-v2",
        encryption_salt: "owner-encrypt-v2",
        http_only: true,
        same_site: "Lax",
        secure: secure,
        max_age: 1_209_600
      )

    conn
    |> secure_headers()
    |> Plug.Session.call(session)
    |> fetch_session()
    |> Phoenix.Controller.fetch_flash()
    |> Plug.CSRFProtection.call(Plug.CSRFProtection.init([]))
    |> assign(:csrf_token, Plug.CSRFProtection.get_csrf_token())
    |> assign(:owner_signed_in, false)
    |> assign(:store, nil)
    |> assign(:active_tab, :stores)
    |> assign(:form, %{})
    |> assign(:notice, nil)
    |> assign(:error, nil)
  end

  @doc false
  def csp,
    do:
      "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; font-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"

  def secure_headers(conn) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("content-security-policy", csp())
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("referrer-policy", "no-referrer")
  end
end
