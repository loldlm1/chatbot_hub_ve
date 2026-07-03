alias AgenticAssistantPlatformVe.Accounts
alias AgenticAssistantPlatformVe.AgenticWorkflows
alias AgenticAssistantPlatformVe.AgenticWorkflowsFixtures
alias AgenticAssistantPlatformVe.Assistants
alias AgenticAssistantPlatformVe.Chat
alias AgenticAssistantPlatformVe.Chat.WorkflowStep
alias AgenticAssistantPlatformVe.ChatFixtures
alias AgenticAssistantPlatformVe.Repo
alias AgenticAssistantPlatformVe.Tenants

unless Mix.env() == :test do
  Mix.raise("Run this browser QA fixture with MIX_ENV=test.")
end

{:ok, _logger_apps} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)

project_root = Path.expand("../../..", __DIR__)
port = String.to_integer(System.get_env("PHASE68_BROWSER_PORT") || "4008")

defmodule Phase68BrowserEndpoint do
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

  defp wait!(_port, 0), do: Mix.raise("Phase 68 browser endpoint did not start.")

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
Phase68BrowserEndpoint.ensure_started!(port)

:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
:ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 300_000)
:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

unique = System.unique_integer([:positive])
email = "phase68-owner-#{unique}@example.test"
password = "phase68-valid-password"

{:ok, _operator} =
  Accounts.create_user(%{
    email: email,
    password: password,
    role: "owner",
    status: "active"
  })

{:ok, tenant} =
  Tenants.create_tenant(%{
    name: "Phase 68 Canary Store",
    status: "active",
    tier: "growth",
    settings: %{}
  })

tenant_scope = Tenants.scope_for_tenant(tenant)
{:ok, _tenant_assistant} = Assistants.ensure_default_tenant_assistant(tenant)
tenant_runtime_scope = AgenticWorkflowsFixtures.tenant_runtime_scope_fixture(tenant)

{:ok, workflow} =
  AgenticWorkflows.create_workflow(tenant_runtime_scope, %{
    key: "planned_tool_answer",
    name: "Phase 68 Canary Workflow",
    description: "Browser QA fixture for canary readiness.",
    status: "active",
    metadata: %{}
  })

{:ok, version} =
  AgenticWorkflows.create_version(
    tenant_runtime_scope,
    workflow,
    AgenticWorkflowsFixtures.runtime_safe_version_attrs(workflow, %{
      version_label: "Phase 68 canary readiness"
    })
  )

assignment =
  AgenticWorkflowsFixtures.assignment_fixture(tenant_runtime_scope, version, "storefront",
    environment: "staging",
    rollout_scope: "assignment_canary"
  )

live_eval =
  AgenticWorkflowsFixtures.live_provider_eval_fixture(tenant_runtime_scope, workflow, version,
    environment: "staging",
    rollout_scope: "assignment_canary"
  )

session = ChatFixtures.chat_session_fixture(tenant_scope)

{:ok, %{turn: turn}} =
  Chat.start_widget_turn(tenant_scope, session.public_id, "Canary readiness",
    client_turn_id: "phase68_browser_#{unique}",
    enqueue?: false
  )

%WorkflowStep{}
|> WorkflowStep.create_changeset(%{
  scope_type: "tenant",
  tenant_id: tenant.id,
  chat_turn_id: turn.id,
  step_index: 1,
  stage: "planner",
  status: "succeeded",
  metadata: %{
    "workflow_runtime_source" => "assignment",
    "workflow_public_id" => workflow.public_id,
    "workflow_version_public_id" => version.public_id,
    "assignment_public_id" => assignment.public_id,
    "environment" => "staging",
    "rollout_scope" => "assignment_canary",
    "adoption_decision" => "selected"
  }
})
|> Repo.insert!()

env = [
  {"BASE_URL", "http://localhost:#{port}"},
  {"PLAYWRIGHT_RESPONSIVE", "true"},
  {"PHASE68_ADMIN_EMAIL", email},
  {"PHASE68_ADMIN_PASSWORD", password},
  {"PHASE68_TENANT_ID", to_string(tenant.id)},
  {"PHASE68_TENANT_WORKFLOW_ID", workflow.public_id},
  {"PHASE68_TENANT_VERSION_ID", version.public_id},
  {"PHASE68_TENANT_ASSIGNMENT_ID", assignment.public_id},
  {"PHASE68_TENANT_LIVE_EVAL_ID", live_eval.public_id}
]

System.delete_env("NO_COLOR")
System.put_env("FORCE_COLOR", "0")

{output, status} =
  System.cmd(
    "npx",
    [
      "playwright",
      "test",
      "tests/admin-phase-68-canary-readiness.spec.mjs",
      "--project",
      "chromium",
      "--project",
      "phone",
      "--reporter",
      "dot"
    ],
    cd: Path.expand("..", __DIR__),
    env: env,
    stderr_to_stdout: true
  )

IO.write(output)

if status != 0 do
  Mix.raise("Phase 68 canary readiness browser smoke failed.")
end
