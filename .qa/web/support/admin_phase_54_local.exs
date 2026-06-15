alias AgenticAssistantPlatformVe.Accounts
alias AgenticAssistantPlatformVe.Assistants
alias AgenticAssistantPlatformVe.Catalog
alias AgenticAssistantPlatformVe.Ecommerce
alias AgenticAssistantPlatformVe.Ecommerce.Product
alias AgenticAssistantPlatformVe.OrganizationWidget
alias AgenticAssistantPlatformVe.Organizations
alias AgenticAssistantPlatformVe.Repo
alias AgenticAssistantPlatformVe.Tenants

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
        Plug.Cowboy.http(AgenticAssistantPlatformVeWeb.Endpoint, [],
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

for relative_path <- [
      "assets/css/app.css.gz",
      "assets/css/widget.css.gz",
      "assets/js/app.js.gz",
      "assets/js/widget_frame.js.gz",
      "assets/js/widget_loader.js.gz"
    ],
    static_root <- [
      Path.join(project_root, "priv/static"),
      Application.app_dir(:agentic_assistant_platform_ve, "priv/static")
    ] do
  _ignored = File.rm(Path.join(static_root, relative_path))
end

for relative_path <- [
      "assets/css/app.css",
      "assets/css/widget.css",
      "assets/js/app.js",
      "assets/js/widget_frame.js",
      "assets/js/widget_loader.js"
    ] do
  source = Path.join([project_root, "priv/static", relative_path])
  destination = Path.join([Application.app_dir(:agentic_assistant_platform_ve, "priv/static"), relative_path])

  same_file? =
    case {File.stat(source), File.stat(destination)} do
      {{:ok, source_stat}, {:ok, destination_stat}} ->
        source_stat.major_device == destination_stat.major_device and
          source_stat.minor_device == destination_stat.minor_device and
          source_stat.inode == destination_stat.inode

      _other ->
        false
    end

  if File.exists?(source) and not same_file? do
    File.mkdir_p!(Path.dirname(destination))
    File.cp!(source, destination)
  end
end

endpoint_config =
  :agentic_assistant_platform_ve
  |> Application.fetch_env!(AgenticAssistantPlatformVeWeb.Endpoint)
  |> Keyword.put(:server, true)
  |> Keyword.put(:check_origin, false)
  |> Keyword.put(:url, host: "localhost", port: port, scheme: "http")
  |> Keyword.put(:http, ip: {127, 0, 0, 1}, port: port)

Application.put_env(:agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint, endpoint_config)

{:ok, _apps} = Application.ensure_all_started(:agentic_assistant_platform_ve)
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

tenant_scope = Tenants.scope_for_tenant(tenant)
widget_origin = "http://localhost:#{port}"

{:ok, organization} =
  Organizations.create_organization(%{
    name: "Phase 54 Browser Organization",
    status: "active",
    kind: "mall",
    settings: %{},
    metadata: %{}
  })

{:ok, _membership} = Organizations.add_tenant(organization, tenant)
{:ok, _origin} = Organizations.add_origin(organization, %{origin: widget_origin})
{:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
{:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)

{:ok, connection_setting} =
  Ecommerce.create_connection_setting(tenant_scope, %{
    name: "Phase 54 Widget Store",
    provider: "custom",
    base_url: "https://phase54-store.example.test",
    status: "active",
    auth_strategy: "bearer",
    credential_hint: "phase54-browser",
    raw_credential: "phase54-browser-token-#{unique}-long-enough",
    source_store_id: "phase54-widget-store",
    settings: %{},
    metadata: %{}
  })

{:ok, {:inserted, _product}} =
  Catalog.upsert_product(
    tenant_scope,
    connection_setting,
    struct!(Product, %{
      contract_version: "2026-05-07",
      external_id: "phase54_widget_red_shoes",
      variant_ids: ["phase54_widget_red_shoes_default"],
      locale: "es-VE",
      slug: "phase54-widget-red-shoes",
      name: "Zapatos rojos Phase 54",
      description: "Zapatos rojos livianos para probar el widget de organizacion.",
      sku: "PHASE54-RED-SHOES",
      categories: ["Calzado"],
      tags: ["zapatos", "rojo"],
      options: [],
      status: "active",
      purchasable: true,
      in_stock: true,
      currency: "USD",
      price_min: "42.00",
      price_max: "42.00",
      popularity_score: "10.0",
      updated_at: ~U[2026-06-14 00:00:00Z],
      checksum: "sha256:phase54_widget_red_shoes",
      url: "https://phase54-store.example.test/products/phase54-widget-red-shoes",
      image_urls: [],
      metadata: %{}
    }),
    enqueue_chunk_index?: false
  )

{:ok, %{raw_token: organization_widget_token}} =
  OrganizationWidget.create_key(organization, %{name: "Phase 54 browser widget"})

env = [
  {"BASE_URL", "http://localhost:#{port}"},
  {"PHASE54_TENANT_ID", to_string(tenant.id)},
  {"PHASE54_TENANT_NAME", tenant.name},
  {"PHASE54_ORGANIZATION_PUBLIC_ID", organization.public_id},
  {"PHASE54_ORGANIZATION_WIDGET_TOKEN", organization_widget_token},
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
      "tests/organization-widget.spec.mjs",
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
