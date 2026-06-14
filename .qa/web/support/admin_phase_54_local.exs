alias ChatbotHubVe.Accounts
alias ChatbotHubVe.Repo
alias ChatbotHubVe.Tenants

unless Mix.env() == :test do
  Mix.raise("Run this browser QA fixture with MIX_ENV=test.")
end

{:ok, _logger_apps} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)

project_root = Path.expand("../../..", __DIR__)
port = String.to_integer(System.get_env("PHASE54_BROWSER_PORT") || "4004")

defmodule Phase54BrowserEndpoint do
  def ensure_started!(port) do
    unless available?(port) do
      {:ok, _server} =
        Plug.Cowboy.http(ChatbotHubVeWeb.Endpoint, [],
          ip: {127, 0, 0, 1},
          port: port
        )
    end

    wait!(port)
  end

  defp available?(port) do
    case :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false], 200) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        true

      {:error, _reason} ->
        false
    end
  end

  defp wait!(port, attempts \\ 40)

  defp wait!(_port, 0), do: Mix.raise("Phase 54 browser endpoint did not start.")

  defp wait!(port, attempts) do
    if available?(port) do
      :ok
    else
      Process.sleep(100)
      wait!(port, attempts - 1)
    end
  end
end

for relative_path <- ["assets/css/app.css.gz", "assets/js/app.js.gz"],
    static_root <- [
      Path.join(project_root, "priv/static"),
      Application.app_dir(:chatbot_hub_ve, "priv/static")
    ] do
  _ignored = File.rm(Path.join(static_root, relative_path))
end

endpoint_config =
  :chatbot_hub_ve
  |> Application.fetch_env!(ChatbotHubVeWeb.Endpoint)
  |> Keyword.put(:server, true)
  |> Keyword.put(:check_origin, false)
  |> Keyword.put(:url, host: "localhost", port: port, scheme: "http")
  |> Keyword.put(:http, ip: {127, 0, 0, 1}, port: port)

Application.put_env(:chatbot_hub_ve, ChatbotHubVeWeb.Endpoint, endpoint_config)

{:ok, _apps} = Application.ensure_all_started(:chatbot_hub_ve)
Phase54BrowserEndpoint.ensure_started!(port)

:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
:ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 300_000)
:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

unique = System.unique_integer([:positive])
email = "phase54-owner-#{unique}@example.test"
password = "phase54-valid-password"

{:ok, _operator} =
  Accounts.create_user(%{
    email: email,
    password: password,
    role: "owner",
    status: "active"
  })

{:ok, tenant} =
  Tenants.create_tenant(%{
    name: "Phase 54 Store",
    status: "active",
    tier: "growth",
    settings: %{}
  })

env = [
  {"BASE_URL", "http://localhost:#{port}"},
  {"PHASE54_TENANT_ID", to_string(tenant.id)},
  {"PHASE54_TENANT_NAME", tenant.name},
  {"PHASE54_ADMIN_EMAIL", email},
  {"PHASE54_ADMIN_PASSWORD", password}
]

System.delete_env("NO_COLOR")
System.put_env("FORCE_COLOR", "0")

{output, status} =
  System.cmd(
    "npx",
    [
      "playwright",
      "test",
      "tests/admin-organizations.spec.mjs",
      "--project",
      "chromium",
      "--reporter",
      "dot"
    ],
    cd: Path.expand("..", __DIR__),
    env: env,
    stderr_to_stdout: true
  )

IO.write(output)

if status != 0 do
  Mix.raise("Phase 54 admin organizations browser smoke failed.")
end
