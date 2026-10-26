alias AgenticAssistantPlatformVe.Accounts
alias AgenticAssistantPlatformVe.AgenticWorkflows
alias AgenticAssistantPlatformVe.AgenticWorkflowsFixtures
alias AgenticAssistantPlatformVe.Assistants
alias AgenticAssistantPlatformVe.Organizations
alias AgenticAssistantPlatformVe.Repo
alias AgenticAssistantPlatformVe.Tenants

unless Mix.env() == :test do
  Mix.raise("Run this browser QA fixture with MIX_ENV=test.")
end

{:ok, _logger_apps} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)

project_root = Path.expand("../../..", __DIR__)
port = String.to_integer(System.get_env("PHASE65_BROWSER_PORT") || "4005")

defmodule Phase65BrowserEndpoint do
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

  defp wait!(_port, 0), do: Mix.raise("Phase 65 browser endpoint did not start.")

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
      Application.app_dir(:agentic_assistant_platform_ve, "priv/static")
    ] do
  _ignored = File.rm(Path.join(static_root, relative_path))
end

for relative_path <- ["assets/css/app.css", "assets/js/app.js"] do
  source = Path.join([project_root, "priv/static", relative_path])

  destination =
    Path.join([Application.app_dir(:agentic_assistant_platform_ve, "priv/static"), relative_path])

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

Application.put_env(
  :agentic_assistant_platform_ve,
  AgenticAssistantPlatformVeWeb.Endpoint,
  endpoint_config
)

{:ok, _apps} = Application.ensure_all_started(:agentic_assistant_platform_ve)
Phase65BrowserEndpoint.ensure_started!(port)

:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
:ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 300_000)
:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

unique = System.unique_integer([:positive])
email = "phase65-owner-#{unique}@example.test"
password = "phase65-valid-password"

{:ok, _operator} =
  Accounts.create_user(%{
    email: email,
    password: password,
    role: "owner",
    status: "active"
  })

{:ok, tenant} =
  Tenants.create_tenant(%{
    name: "Phase 65 Simulation Store",
    status: "active",
    tier: "growth",
    settings: %{}
  })

tenant_scope = Tenants.scope_for_tenant(tenant)
{:ok, _tenant_assistant} = Assistants.ensure_default_tenant_assistant(tenant)

{:ok, tenant_workflow} =
  AgenticWorkflows.create_workflow(tenant_scope, %{
    key: "planned_tool_answer",
    name: "Phase 65 Tenant Simulation Workflow",
    description: "Browser QA fixture for tenant simulation.",
    status: "active",
    metadata: %{}
  })

{:ok, tenant_version} =
  AgenticWorkflows.create_version(
    tenant_scope,
    tenant_workflow,
    AgenticWorkflowsFixtures.runtime_safe_version_attrs(tenant_workflow, %{
      version_label: "Phase 65 tenant runtime"
    })
  )

{:ok, organization} =
  Organizations.create_organization(%{
    name: "Phase 65 Simulation Mall",
    status: "active",
    kind: "mall",
    settings: %{},
    metadata: %{}
  })

{:ok, _membership} = Organizations.add_tenant(organization, tenant)
{:ok, organization_assistant} = Assistants.ensure_default_organization_assistant(organization)
knowledge_scope = Assistants.get_default_knowledge_scope(organization_assistant)
{:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)

{:ok, organization_workflow} =
  AgenticWorkflows.create_workflow(organization, %{
    key: "planned_tool_answer",
    name: "Phase 65 Organization Simulation Workflow",
    description: "Browser QA fixture for organization simulation.",
    status: "active",
    metadata: %{}
  })

{:ok, organization_version} =
  AgenticWorkflows.create_version(
    organization,
    organization_workflow,
    AgenticWorkflowsFixtures.runtime_safe_version_attrs(organization_workflow, %{
      version_label: "Phase 65 organization runtime"
    })
  )

env = [
  {"BASE_URL", "http://localhost:#{port}"},
  {"PHASE65_ADMIN_EMAIL", email},
  {"PHASE65_ADMIN_PASSWORD", password},
  {"PHASE65_TENANT_ID", to_string(tenant.id)},
  {"PHASE65_TENANT_WORKFLOW_ID", tenant_workflow.public_id},
  {"PHASE65_TENANT_VERSION_ID", tenant_version.public_id},
  {"PHASE65_TENANT_WORKFLOW_NAME", tenant_workflow.name},
  {"PHASE65_ORGANIZATION_ID", to_string(organization.id)},
  {"PHASE65_ORGANIZATION_WORKFLOW_ID", organization_workflow.public_id},
  {"PHASE65_ORGANIZATION_VERSION_ID", organization_version.public_id}
]

System.delete_env("NO_COLOR")
System.put_env("FORCE_COLOR", "0")

{output, status} =
  System.cmd(
    "npx",
    [
      "playwright",
      "test",
      "tests/admin-workflow-simulation.spec.mjs",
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
  Mix.raise("Phase 65 workflow simulation browser smoke failed.")
end
