alias AgenticAssistantPlatformVe.Accounts
alias AgenticAssistantPlatformVe.AdminOperations
alias AgenticAssistantPlatformVe.ApiKeys
alias AgenticAssistantPlatformVe.Catalog
alias AgenticAssistantPlatformVe.Catalog.SyncRun
alias AgenticAssistantPlatformVe.Chat
alias AgenticAssistantPlatformVe.Chat.ContextManifests
alias AgenticAssistantPlatformVe.Chat.Message
alias AgenticAssistantPlatformVe.Chat.PromptBuilder
alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
alias AgenticAssistantPlatformVe.Chat.Runtime.CapabilityManifest
alias AgenticAssistantPlatformVe.Ecommerce
alias AgenticAssistantPlatformVe.Ecommerce.Product
alias AgenticAssistantPlatformVe.LLM.Attempt
alias AgenticAssistantPlatformVe.LLM.Attempts
alias AgenticAssistantPlatformVe.LLM.PromptBudget
alias AgenticAssistantPlatformVe.RAG.Chunks
alias AgenticAssistantPlatformVe.Repo
alias AgenticAssistantPlatformVe.Tenants

unless Mix.env() == :test do
  Mix.raise("Run this baseline with MIX_ENV=test.")
end

{:ok, _logger_apps} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)

project_root = Path.expand("../../..", __DIR__)

defmodule Phase51BrowserEndpoint do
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

  defp wait!(_port, 0), do: Mix.raise("Phase 51 browser endpoint did not start.")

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

endpoint_config =
  :agentic_assistant_platform_ve
  |> Application.fetch_env!(AgenticAssistantPlatformVeWeb.Endpoint)
  |> Keyword.put(:server, true)
  |> Keyword.put(:check_origin, false)
  |> Keyword.put(:url, host: "localhost", port: 4002, scheme: "http")
  |> Keyword.put(:http, ip: {127, 0, 0, 1}, port: 4002)

Application.put_env(:agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint, endpoint_config)

{:ok, _apps} = Application.ensure_all_started(:agentic_assistant_platform_ve)
Phase51BrowserEndpoint.ensure_started!(4002)

:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
:ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 300_000)
:ok = Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

email = "phase51-owner@example.test"
password = "phase51-valid-password"

{:ok, _operator} =
  Accounts.create_user(%{
    email: email,
    password: password,
    role: "owner",
    status: "active"
  })

{:ok, tenant} =
  Tenants.create_tenant(%{
    name: "Phase 51 Synthetic Store",
    status: "active",
    tier: "growth",
    settings: %{}
  })

scope = Tenants.scope_for_tenant(tenant)
{:ok, _origin} = Tenants.add_origin(scope, %{origin: "https://phase51-store.example.test"})

{:ok, connection} =
  Ecommerce.create_connection_setting(scope, %{
    name: "Phase 51 Read-only Store",
    provider: "custom",
    source_store_id: "phase51-store",
    base_url: "https://phase51-store.example.test",
    status: "active",
    auth_strategy: "bearer",
    credential_hint: "test fixture",
    raw_credential: "PHASE51_PRIVATE_CONNECTION_CREDENTIAL",
    settings: %{},
    metadata: %{}
  })

catalog_product = %Product{
  contract_version: "2026-05-07",
  external_id: "phase51-product",
  variant_ids: ["phase51-product-default"],
  locale: "en-US",
  slug: "phase51-product",
  name: "Phase 51 Fixture Product",
  description: "Synthetic read-only catalog product.",
  sku: "PHASE51-SKU",
  categories: ["Fixture"],
  tags: ["qa"],
  options: [],
  status: "active",
  purchasable: true,
  in_stock: true,
  currency: "USD",
  price_min: "12.00",
  price_max: "12.00",
  popularity_score: "1.0",
  updated_at: ~U[2026-06-07 12:00:00Z],
  checksum: "sha256:phase51-product",
  url: "https://phase51-store.example.test/products/phase51-product",
  image_urls: [],
  metadata: %{}
}

{:ok, {:inserted, product}} =
  Catalog.upsert_product(scope, connection, catalog_product, enqueue_chunk_index?: false)

{:ok, %{chunks: _chunks}} = Chunks.upsert_product_chunks(scope, product)

sync_run =
  %SyncRun{}
  |> SyncRun.start_changeset(%{
    tenant_id: tenant.id,
    ecommerce_connection_setting_id: connection.id,
    status: "running",
    sync_mode: "full",
    started_at: ~U[2026-06-07 12:01:00Z],
    metadata: %{}
  })
  |> Repo.insert!()

sync_run
|> SyncRun.complete_changeset(%{
  status: "succeeded",
  finished_at: ~U[2026-06-07 12:01:10Z],
  products_seen: 1,
  products_inserted: 1,
  products_updated: 0,
  products_soft_deleted: 0,
  metadata: %{}
})
|> Repo.update!()

{:ok, %{api_key: _api_key, raw_token: _discarded_raw_token}} =
  ApiKeys.create_key(scope, "widget", %{
    name: "Phase 51 Widget",
    scopes: ["widget:chat"],
    metadata: %{"created_from" => "phase51_browser_fixture"}
  })

{:ok, _catalog_job} = AdminOperations.enqueue_catalog_sync(scope, connection.id)

{:ok, session} = Chat.start_session(scope, origin: "https://phase51-store.example.test")

{:ok, %{turn: turn}} =
  Chat.start_widget_turn(
    scope,
    session.public_id,
    "Mi correo es phase51@example.com y token aapv_wgt_phase51secret",
    client_turn_id: "phase51_browser_baseline",
    enqueue?: false,
    metadata: %{"evaluation_runner" => "phase51_browser_baseline"}
  )

user_message = Repo.get!(Message, turn.user_message_id)

{:ok, started_attempt} =
  Attempts.create_started(scope, %{
    chat_session_id: session.id,
    user_message_id: turn.user_message_id,
    provider: "fake",
    model: "fake:test",
    attempt_number: 1,
    input_hash: :crypto.hash(:sha256, "phase51 browser baseline"),
    input_message_count: 1,
    metadata: %{
      "workflow_phase" => "planner",
      "execution_mode" => "synthetic_local",
      "route_id" => "fake/test",
      "provider_elapsed_ms" => 160,
      "failure_category" => "provider_timeout",
      "failure_subcategory" => "provider_timeout",
      "retry_economics" => "route_fallback",
      "response_retry_decision" => "ordered_route_fallback",
      "authorization" => "Bearer PHASE51_EVIDENCE_PRIVATE_AUTHORIZATION"
    }
  })

attempt =
  started_attempt
  |> Attempt.update_changeset(%{
    status: "failed",
    latency_ms: 180,
    input_tokens: 24,
    output_tokens: 0,
    estimated_cost_micros: 12,
    provider_actual_cost_micros: 11,
    error_type: "timeout",
    error_message: "PHASE51_EVIDENCE_PRIVATE_PROVIDER_BODY"
  })
  |> Repo.update!()

{:ok, second_started_attempt} =
  Attempts.create_started(scope, %{
    chat_session_id: session.id,
    user_message_id: turn.user_message_id,
    provider: "fake",
    model: "fake:comparison",
    attempt_number: 2,
    input_hash: :crypto.hash(:sha256, "phase51 evidence comparison"),
    input_message_count: 1,
    metadata: %{
      "workflow_phase" => "answer",
      "execution_mode" => "synthetic_local",
      "route_id" => "fake/comparison",
      "provider_elapsed_ms" => 140,
      "failure_category" => "provider_timeout",
      "failure_subcategory" => "provider_timeout",
      "retry_economics" => "route_fallback",
      "response_retry_decision" => "ordered_route_fallback"
    }
  })

second_attempt =
  second_started_attempt
  |> Attempt.update_changeset(%{
    status: "failed",
    latency_ms: 155,
    input_tokens: 18,
    output_tokens: 0,
    estimated_cost_micros: 9,
    provider_actual_cost_micros: 8,
    error_type: "timeout",
    error_message: "PHASE51_EVIDENCE_SECOND_PRIVATE_PROVIDER_BODY"
  })
  |> Ecto.Changeset.change(inserted_at: DateTime.add(attempt.inserted_at, -1, :second))
  |> Repo.update!()

sha256 = fn value ->
  value
  |> then(&:crypto.hash(:sha256, &1))
  |> Base.encode16(case: :lower)
end

planner_prompt = PromptBuilder.planner_prompt()
capability_manifest = CapabilityManifest.build(scope)
capability_prompt = CapabilityManifest.render(capability_manifest)
capability_tokens = PromptBudget.messages_tokens([%{content: capability_prompt}])

{:ok, _manifest} =
  ContextManifests.create_for_attempt(scope, attempt, %{
    "input_token_estimate" => 40 + capability_tokens,
    "source_tokens" => %{
      "planner_contract" => 20,
      "runtime_capabilities" => capability_tokens,
      "latest_user_message" => 20
    },
    "metadata" => %{
      "prompt_kind" => "planner",
      "planner_stage" => "initial",
      "prompt_window" => %{
        "policy" => "phase_50_layer_window_v1",
        "hard_input_cap_tokens" => 100,
        "selected_message_count" => 3,
        "omitted_count" => 0,
        "omitted_token_estimate" => 0,
        "omitted_layers" => []
      }
    },
    "layers" => [
      %{
        "name" => "planner_contract",
        "token_estimate" => 20,
        "messages" => [
          %{
            "role" => "system",
            "content_sha256" => sha256.(planner_prompt),
            "token_estimate" => 20,
            "layer_version" => PromptLayerRegistry.version()
          }
        ]
      },
      %{
        "name" => "latest_user_message",
        "token_estimate" => 20,
        "messages" => [
          %{
            "role" => "user",
            "format" => "text",
            "content_sha256" => sha256.(user_message.content_redacted),
            "token_estimate" => 20,
            "source_metadata" => %{"sequence" => user_message.sequence}
          }
        ]
      },
      %{
        "name" => "runtime_capabilities",
        "layer_id" => "runtime_capability_manifest",
        "token_estimate" => capability_tokens,
        "messages" => [
          %{
            "role" => "system",
            "content_sha256" => sha256.(capability_prompt),
            "token_estimate" => capability_tokens,
            "layer_version" => PromptLayerRegistry.version(),
            "source_metadata" => %{
              "capability_manifest" => CapabilityManifest.audit_projection(capability_manifest)
            }
          }
        ]
      }
    ]
  })

env = [
  {"BASE_URL", "http://localhost:4002"},
  {"PLAYWRIGHT_RESPONSIVE", "true"},
  {"PHASE51_TENANT_ID", to_string(tenant.id)},
  {"PHASE51_TENANT_PUBLIC_ID", tenant.public_id},
  {"PHASE51_TENANT_NAME", tenant.name},
  {"PHASE51_PRODUCT_ID", to_string(product.id)},
  {"PHASE51_SESSION_ID", session.public_id},
  {"PHASE51_TURN_ID", turn.public_id},
  {"PHASE51_ATTEMPT_ID", to_string(attempt.id)},
  {"PHASE51_SECOND_ATTEMPT_ID", to_string(second_attempt.id)},
  {"PHASE51_ADMIN_EMAIL", email},
  {"PHASE51_ADMIN_PASSWORD", password},
  {"ADMIN_TENANT_ID", to_string(tenant.id)},
  {"ADMIN_EMAIL", email},
  {"ADMIN_PASSWORD", password}
]

System.delete_env("NO_COLOR")
System.put_env("FORCE_COLOR", "0")

specs =
  System.get_env(
    "PHASE51_BROWSER_SPECS",
    Enum.join(
      [
        "tests/admin-phase-51-baseline.spec.mjs",
        "tests/admin-evidence-tools.spec.mjs",
        "tests/admin-phase-51-responsive.spec.mjs",
        "tests/admin-phase-51-accessibility.spec.mjs"
      ],
      ","
    )
  )
  |> String.split(",", trim: true)

project_args =
  System.get_env("PHASE51_BROWSER_PROJECTS", "")
  |> String.split(",", trim: true)
  |> Enum.flat_map(&["--project", &1])

{output, status} =
  System.cmd(
    "npx",
    ["playwright", "test"] ++ specs ++ project_args,
    cd: Path.expand("..", __DIR__),
    env: env,
    stderr_to_stdout: true
  )

IO.write(output)

if status != 0 do
  Mix.raise("Phase 51 admin browser baseline failed.")
end
