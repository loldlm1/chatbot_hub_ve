defmodule AgenticAssistantPlatformVe.Seeds do
  @moduledoc """
  Idempotent platform seed baseline.

  Seeds are intentionally limited to global LLM model catalog data. Explicit
  staging setup helpers exist for release QA fixtures and keep raw tokens hidden
  unless a caller deliberately asks for a one-time reveal.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Templates.PlannedToolAnswer
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Widget

  @app :agentic_assistant_platform_ve
  @seed_contract "phase51_sprint16_model_catalog"
  @phase54_seed_contract "phase54_staging_organization_widget_setup"
  @phase54_default_origin "http://82.39.186.26:34159"
  @phase54_default_organization_name "Phase 54 QA Mall"
  @phase54_default_tenants [
    %{
      name: "Phase 54 QA Principal Store",
      source_store_id: "phase54-main-store",
      base_url: "https://phase54-main.example.com",
      products: [
        %{
          external_id: "phase54_main_red_shoes",
          name: "Zapatos rojos Phase 54 principal",
          description: "Zapatos rojos deportivos disponibles en la tienda principal.",
          price_min: "39.90",
          price_max: "39.90",
          categories: ["Calzado", "Deportivo"],
          tags: ["phase54", "zapatos", "rojos"]
        },
        %{
          external_id: "phase54_main_black_bag",
          name: "Bolso negro Phase 54 principal",
          description: "Bolso negro urbano para comparar resultados no relacionados.",
          price_min: "24.50",
          price_max: "24.50",
          categories: ["Accesorios"],
          tags: ["phase54", "bolso"]
        }
      ]
    },
    %{
      name: "Phase 54 QA Sucursal Store",
      source_store_id: "phase54-branch-store",
      base_url: "https://phase54-branch.example.com",
      products: [
        %{
          external_id: "phase54_branch_red_shoes",
          name: "Zapatos rojos Phase 54 sucursal",
          description: "Zapatos rojos livianos disponibles en la sucursal.",
          price_min: "42.00",
          price_max: "42.00",
          categories: ["Calzado", "Casual"],
          tags: ["phase54", "zapatos", "rojos"]
        },
        %{
          external_id: "phase54_branch_blue_hat",
          name: "Gorra azul Phase 54 sucursal",
          description: "Gorra azul de prueba para validar aislamiento de consultas.",
          price_min: "12.00",
          price_max: "12.00",
          categories: ["Accesorios"],
          tags: ["phase54", "gorra"]
        }
      ]
    }
  ]
  @phase56_seed_contract "phase56_spree_store_ve_rag_search_setup"
  @phase56_default_origin "http://82.39.186.26:34159"
  @phase56_default_tenant_name "Spree Store VE Staging"
  @phase56_default_source_store_id "tienda_demo_1"
  @phase56_default_base_url "http://82.39.186.26:34159"
  @phase56_default_public_storefront_base_url "http://82.39.186.26:34161/ve/es"
  @phase56_runtime_env_var "SPREE_STORE_TOKEN"
  @phase67_seed_contract "phase67_planned_tool_answer_workflow_bootstrap"
  @phase67_default_environment "staging"
  @phase67_default_rollout_scope "assignment_live"
  @phase67_surface "storefront"
  @phase67_eval_suite_ref "workflow_eval.planned_tool_answer.required_v1"
  @phase68_seed_contract "phase68_live_provider_readiness_eval"
  @phase68_canary_observe_contract "phase68_canary_observation"
  @phase69_default_observe_contract "phase69_default_observation"
  @phase68_default_environment "staging"
  @phase68_default_rollout_scope "assignment_canary"
  @phase69_default_rollout_scope "assignment_default"
  @phase68_surface "storefront"
  @phase68_live_eval_suite_ref "workflow_eval.planned_tool_answer.live_provider_readiness_v1"
  @phase68_live_eval_runner "live_provider_readiness"

  @static_models [
    %{
      model_id: "openai/gpt-5.4-nano",
      label: "OpenRouter GPT 5.4 Nano",
      catalog_position: 1,
      prompt_micros_per_million: 200_000,
      completion_micros_per_million: 1_250_000,
      context_length: 400_000,
      max_completion_tokens: 128_000,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "openai/gpt-oss-120b",
      label: "OpenRouter GPT OSS 120B",
      catalog_position: 2,
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "openai/gpt-oss-20b",
      label: "OpenRouter GPT OSS 20B",
      catalog_position: 3,
      prompt_micros_per_million: 30_000,
      completion_micros_per_million: 140_000,
      context_length: 131_072,
      max_completion_tokens: 131_072,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "deepseek/deepseek-v4-flash",
      label: "OpenRouter DeepSeek V4 Flash",
      catalog_position: 4,
      prompt_micros_per_million: 100_000,
      completion_micros_per_million: 200_000,
      context_length: 1_048_576,
      max_completion_tokens: 16_384,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "minimax/minimax-m2.7",
      label: "OpenRouter MiniMax M2.7",
      catalog_position: 5,
      prompt_micros_per_million: 260_000,
      completion_micros_per_million: 1_200_000,
      context_length: 204_800,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemini-3.1-flash-lite",
      label: "OpenRouter Gemini 3.1 Flash Lite",
      catalog_position: 6,
      prompt_micros_per_million: 250_000,
      completion_micros_per_million: 1_500_000,
      context_length: 1_048_576,
      max_completion_tokens: 65_536,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemma-4-26b-a4b-it",
      label: "OpenRouter Gemma 4 26B A4B",
      catalog_position: 7,
      prompt_micros_per_million: 60_000,
      completion_micros_per_million: 330_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemma-4-31b-it",
      label: "OpenRouter Gemma 4 31B",
      catalog_position: 8,
      prompt_micros_per_million: 130_000,
      completion_micros_per_million: 380_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    }
  ]

  @strict_capabilities %{
    "reasoning" => true,
    "tools" => true,
    "tool_choice" => true,
    "structured_outputs" => true,
    "response_format" => true
  }

  def run(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    Repo.transaction(fn ->
      now = Keyword.get_lazy(opts, :now, &utc_now/0)

      summaries =
        @static_models
        |> Enum.map(&seed_model(&1, now))

      %{
        model_catalog: %{
          seeded_count: length(summaries),
          created_count: Enum.count(summaries, &(&1.status == "created")),
          updated_count: Enum.count(summaries, &(&1.status == "updated")),
          route_count: length(OpenRouterCatalog.tenant_selectable_route_ids()),
          route_ids: OpenRouterCatalog.tenant_selectable_route_ids(),
          runtime_models: runtime_openrouter_models()
        }
      }
    end)
    |> case do
      {:ok, summary} -> {:ok, summary}
      {:error, reason} -> {:error, reason}
    end
  end

  def run!(opts \\ []) do
    case run(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase54_staging_setup(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    Repo.transaction(fn ->
      organization =
        ensure_phase54_organization!(
          Keyword.get(opts, :organization_name, @phase54_default_organization_name)
        )

      origin = Keyword.get(opts, :origin, @phase54_default_origin)
      organization_origin = ensure_organization_origin!(organization, origin)

      tenants =
        opts
        |> Keyword.get(:tenants, @phase54_default_tenants)
        |> Enum.with_index()
        |> Enum.map(fn {tenant_spec, index} ->
          ensure_phase54_tenant_bundle!(organization, tenant_spec, origin, index)
        end)

      assistant = ensure_phase54_assistant!(organization, tenants)
      settings = ensure_phase54_widget_settings!(organization)
      token_summary = maybe_create_phase54_widget_token(organization, opts)

      %{
        phase54_staging: %{
          seed_contract: @phase54_seed_contract,
          organization_name: organization.name,
          organization_public_id: organization.public_id,
          organization_origin: organization_origin.origin,
          tenant_count: length(tenants),
          tenant_public_ids: Enum.map(tenants, & &1.tenant.public_id),
          source_store_ids: Enum.map(tenants, & &1.connection.source_store_id),
          assistant_public_id: assistant.public_id,
          knowledge_scope_tenant_count: length(tenants),
          widget_settings_enabled: settings.enabled,
          product_count: Enum.sum(Enum.map(tenants, & &1.product_count)),
          widget_token: token_summary
        }
      }
    end)
    |> case do
      {:ok, summary} -> {:ok, summary}
      {:error, reason} -> {:error, reason}
    end
  end

  def phase54_staging_setup!(opts \\ []) do
    case phase54_staging_setup(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase56_staging_setup(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    Repo.transaction(fn ->
      tenant =
        ensure_phase56_tenant!(Keyword.get(opts, :tenant_name, @phase56_default_tenant_name))

      scope = Tenants.scope_for_tenant(tenant)
      origin = ensure_tenant_origin!(scope, Keyword.get(opts, :origin, @phase56_default_origin))
      widget_settings = ensure_phase56_widget_settings!(scope)
      connection = ensure_phase56_connection!(scope, opts)
      widget_token = phase56_token_summary(scope, "widget", opts[:reveal_widget_token] == true)

      integration_token =
        phase56_token_summary(scope, "integration", opts[:reveal_integration_token] == true)

      product_count = phase56_product_count(scope)
      active_product_count = phase56_product_count(scope, "active")

      %{
        phase56_staging: %{
          seed_contract: @phase56_seed_contract,
          tenant_name: tenant.name,
          tenant_public_id: tenant.public_id,
          tenant_origin: origin.origin,
          widget_settings_enabled: widget_settings.enabled,
          connection_provider: connection.provider,
          connection_source_store_id: connection.source_store_id,
          connection_base_url: connection.base_url,
          public_storefront_base_url:
            connection.metadata["public_storefront_base_url"] ||
              connection.metadata[:public_storefront_base_url],
          connection_credential_source: connection.credential_source,
          connection_credential_status: connection.credential_status,
          catalog_product_count: product_count,
          active_catalog_product_count: active_product_count,
          widget_token: widget_token,
          integration_token: integration_token
        }
      }
    end)
    |> case do
      {:ok, summary} -> {:ok, summary}
      {:error, reason} -> {:error, reason}
    end
  end

  def phase56_staging_setup!(opts \\ []) do
    case phase56_staging_setup(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase67_workflow_bootstrap(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    with {:ok, %Tenant{} = tenant} <- phase67_tenant(opts),
         scope = Tenants.scope_for_tenant(tenant),
         {:ok, %Scope{} = scope} <- Tenants.ensure_active_scope(scope),
         {:ok, %RuntimeScope{} = runtime_scope} <- RuntimeScope.from_tenant(tenant),
         {:ok, setup} <- do_phase67_workflow_bootstrap(scope, runtime_scope, opts) do
      {:ok, %{phase67_workflow_bootstrap: setup}}
    end
  end

  def phase67_workflow_bootstrap!(opts \\ []) do
    case phase67_workflow_bootstrap(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase68_live_eval(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    with environment = phase67_option(opts, :environment, @phase68_default_environment),
         :ok <- ensure_phase68_environment(environment),
         rollout_scope = phase67_option(opts, :rollout_scope, @phase68_default_rollout_scope),
         {:ok, %Tenant{} = tenant} <- phase67_tenant(opts),
         scope = Tenants.scope_for_tenant(tenant),
         {:ok, %Scope{} = scope} <- Tenants.ensure_active_scope(scope),
         {:ok, %RuntimeScope{} = runtime_scope} <- RuntimeScope.from_tenant(tenant),
         {:ok, workflow} <- phase68_workflow(scope),
         {:ok, version} <- phase68_workflow_version(scope, workflow),
         {:ok, assignment} <- phase68_assignment(runtime_scope, environment, rollout_scope),
         {:ok, eval_run, eval_status} <-
           ensure_phase68_live_eval(scope, workflow, version, environment, rollout_scope, opts) do
      {:ok,
       %{
         phase68_live_eval:
           phase68_live_eval_summary(
             runtime_scope,
             workflow,
             version,
             assignment,
             eval_run,
             eval_status,
             environment,
             rollout_scope
           )
       }}
    end
  end

  def phase68_live_eval!(opts \\ []) do
    case phase68_live_eval(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase68_canary_observe(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    with environment = phase67_option(opts, :environment, @phase68_default_environment),
         :ok <- ensure_phase68_environment(environment),
         rollout_scope = phase67_option(opts, :rollout_scope, @phase68_default_rollout_scope),
         {:ok, %Tenant{} = tenant} <- phase67_tenant(opts),
         scope = Tenants.scope_for_tenant(tenant),
         {:ok, %Scope{} = scope} <- Tenants.ensure_active_scope(scope),
         {:ok, %RuntimeScope{} = runtime_scope} <- RuntimeScope.from_tenant(tenant),
         {:ok, workflow} <- phase68_workflow(scope),
         {:ok, version} <- phase68_workflow_version(scope, workflow),
         observation_opts = phase68_observation_opts(environment, rollout_scope, opts),
         {:ok, observation} <-
           AgenticWorkflows.canary_observation_summary(scope, workflow, version, observation_opts),
         {:ok, audit_status} <-
           maybe_record_phase68_canary_observation(
             scope,
             workflow,
             version,
             observation_opts,
             opts
           ) do
      {:ok,
       %{
         phase68_canary_observe:
           phase68_canary_observe_summary(
             runtime_scope,
             workflow,
             version,
             observation,
             audit_status,
             environment,
             rollout_scope
           )
       }}
    end
  end

  def phase68_canary_observe!(opts \\ []) do
    case phase68_canary_observe(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def phase69_default_observe(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    with environment = phase67_option(opts, :environment, @phase68_default_environment),
         :ok <- ensure_phase68_environment(environment),
         rollout_scope = phase67_option(opts, :rollout_scope, @phase69_default_rollout_scope),
         :ok <- ensure_phase69_default_scope(rollout_scope),
         {:ok, %Tenant{} = tenant} <- phase67_tenant(opts),
         scope = Tenants.scope_for_tenant(tenant),
         {:ok, %Scope{} = scope} <- Tenants.ensure_active_scope(scope),
         {:ok, %RuntimeScope{} = runtime_scope} <- RuntimeScope.from_tenant(tenant),
         {:ok, workflow} <- phase68_workflow(scope),
         {:ok, version} <- phase68_workflow_version(scope, workflow),
         observation_opts = phase69_default_observation_opts(environment, rollout_scope, opts),
         {:ok, observation} <-
           AgenticWorkflows.default_observation_summary(
             scope,
             workflow,
             version,
             observation_opts
           ),
         {:ok, audit_status} <-
           maybe_record_phase69_default_observation(
             scope,
             workflow,
             version,
             observation_opts,
             opts
           ) do
      {:ok,
       %{
         phase69_default_observe:
           phase69_default_observe_summary(
             runtime_scope,
             workflow,
             version,
             observation,
             audit_status,
             environment,
             rollout_scope
           )
       }}
    end
  end

  def phase69_default_observe!(opts \\ []) do
    case phase69_default_observe(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def print_summary({:ok, summary}), do: print_summary(summary)

  def print_summary(%{} = summary) do
    catalog = summary.model_catalog

    IO.puts("Seed summary:")
    IO.puts("  model_catalog.seeded_count: #{catalog.seeded_count}")
    IO.puts("  model_catalog.created_count: #{catalog.created_count}")
    IO.puts("  model_catalog.updated_count: #{catalog.updated_count}")
    IO.puts("  model_catalog.route_count: #{catalog.route_count}")
    IO.puts("  model_catalog.routes: #{Enum.join(catalog.route_ids, ",")}")

    :ok
  end

  def print_phase54_staging_summary({:ok, summary}), do: print_phase54_staging_summary(summary)

  def print_phase54_staging_summary(%{phase54_staging: setup}) do
    IO.puts("Phase 54 staging setup summary:")
    IO.puts("  organization.name: #{setup.organization_name}")
    IO.puts("  organization.public_id: #{setup.organization_public_id}")
    IO.puts("  organization.origin: #{setup.organization_origin}")
    IO.puts("  tenants.count: #{setup.tenant_count}")
    IO.puts("  tenants.public_ids: #{Enum.join(setup.tenant_public_ids, ",")}")
    IO.puts("  tenants.source_store_ids: #{Enum.join(setup.source_store_ids, ",")}")
    IO.puts("  assistant.public_id: #{setup.assistant_public_id}")
    IO.puts("  knowledge_scope.tenant_count: #{setup.knowledge_scope_tenant_count}")
    IO.puts("  widget_settings.enabled: #{setup.widget_settings_enabled}")
    IO.puts("  catalog.product_count: #{setup.product_count}")
    IO.puts("  widget_token.status: #{setup.widget_token.status}")
    maybe_print_phase54_widget_token(setup.widget_token)

    :ok
  end

  def print_phase56_staging_summary({:ok, summary}), do: print_phase56_staging_summary(summary)

  def print_phase56_staging_summary(%{phase56_staging: setup}) do
    IO.puts("Phase 56 staging setup summary:")
    IO.puts("  tenant.name: #{setup.tenant_name}")
    IO.puts("  tenant.public_id: #{setup.tenant_public_id}")
    IO.puts("  tenant.origin: #{setup.tenant_origin}")
    IO.puts("  widget_settings.enabled: #{setup.widget_settings_enabled}")
    IO.puts("  connection.provider: #{setup.connection_provider}")
    IO.puts("  connection.source_store_id: #{setup.connection_source_store_id}")
    IO.puts("  connection.base_url: #{setup.connection_base_url}")
    IO.puts("  connection.public_storefront_base_url: #{setup.public_storefront_base_url}")
    IO.puts("  connection.credential_source: #{setup.connection_credential_source}")
    IO.puts("  connection.credential_status: #{setup.connection_credential_status}")
    IO.puts("  catalog.product_count: #{setup.catalog_product_count}")
    IO.puts("  catalog.active_product_count: #{setup.active_catalog_product_count}")
    IO.puts("  widget_token.status: #{setup.widget_token.status}")
    maybe_print_phase56_token("widget_token", setup.widget_token)
    IO.puts("  integration_token.status: #{setup.integration_token.status}")
    maybe_print_phase56_token("integration_token", setup.integration_token)

    :ok
  end

  def print_phase67_workflow_bootstrap_summary({:ok, summary}),
    do: print_phase67_workflow_bootstrap_summary(summary)

  def print_phase67_workflow_bootstrap_summary(%{phase67_workflow_bootstrap: setup}) do
    IO.puts("Phase 67 workflow bootstrap summary:")
    IO.puts("  tenant.public_id: #{setup.tenant_public_id}")
    IO.puts("  assistant.public_id: #{setup.assistant_public_id}")
    IO.puts("  workflow.key: #{setup.workflow_key}")
    IO.puts("  workflow.public_id: #{setup.workflow_public_id}")
    IO.puts("  workflow.status: #{setup.workflow_status}")
    IO.puts("  workflow_version.public_id: #{setup.workflow_version_public_id}")
    IO.puts("  workflow_version.number: #{setup.workflow_version_number}")
    IO.puts("  workflow_version.status: #{setup.workflow_version_status}")
    IO.puts("  eval_run.public_id: #{setup.eval_run_public_id || "none"}")
    IO.puts("  eval_run.status: #{setup.eval_run_status}")
    IO.puts("  gate_decision.public_id: #{setup.gate_decision_public_id || "none"}")
    IO.puts("  gate_decision.decision: #{setup.gate_decision || "none"}")
    IO.puts("  assignment.public_id: #{setup.assignment_public_id || "none"}")
    IO.puts("  assignment.status: #{setup.assignment_status}")
    IO.puts("  environment: #{setup.environment}")
    IO.puts("  rollout_scope: #{setup.rollout_scope}")
    IO.puts("  graph_hash: #{setup.graph_hash}")
    IO.puts("  compiled_hash: #{setup.compiled_hash}")

    :ok
  end

  def print_phase68_live_eval_summary({:ok, summary}),
    do: print_phase68_live_eval_summary(summary)

  def print_phase68_live_eval_summary(%{phase68_live_eval: setup}) do
    IO.puts("Phase 68 live provider readiness eval summary:")
    IO.puts("  tenant.public_id: #{setup.tenant_public_id}")
    IO.puts("  assistant.public_id: #{setup.assistant_public_id}")
    IO.puts("  workflow.key: #{setup.workflow_key}")
    IO.puts("  workflow.public_id: #{setup.workflow_public_id}")
    IO.puts("  workflow_version.public_id: #{setup.workflow_version_public_id}")
    IO.puts("  workflow_version.number: #{setup.workflow_version_number}")
    IO.puts("  assignment.public_id: #{setup.assignment_public_id}")
    IO.puts("  live_eval.status: #{setup.live_eval_status}")
    IO.puts("  live_eval.public_id: #{setup.live_eval_public_id || "none"}")
    IO.puts("  live_eval.conclusion: #{setup.live_eval_conclusion || "none"}")
    IO.puts("  live_eval.runner: #{setup.live_eval_runner}")
    IO.puts("  environment: #{setup.environment}")
    IO.puts("  rollout_scope: #{setup.rollout_scope}")
    IO.puts("  graph_hash: #{setup.graph_hash}")
    IO.puts("  compiled_hash: #{setup.compiled_hash}")

    :ok
  end

  def print_phase68_canary_observe_summary({:ok, summary}),
    do: print_phase68_canary_observe_summary(summary)

  def print_phase68_canary_observe_summary(%{phase68_canary_observe: setup}) do
    IO.puts("Phase 68 canary observation summary:")
    IO.puts("  tenant.public_id: #{setup.tenant_public_id}")
    IO.puts("  assistant.public_id: #{setup.assistant_public_id}")
    IO.puts("  workflow.key: #{setup.workflow_key}")
    IO.puts("  workflow.public_id: #{setup.workflow_public_id}")
    IO.puts("  workflow_version.public_id: #{setup.workflow_version_public_id}")
    IO.puts("  workflow_version.number: #{setup.workflow_version_number}")
    IO.puts("  assignment.public_id: #{setup.assignment_public_id || "none"}")
    IO.puts("  runtime.default: #{setup.runtime_default}")
    IO.puts("  canary.scope: #{setup.environment}.#{setup.rollout_scope}")
    IO.puts("  deterministic_gate.status: #{setup.deterministic_gate_status}")
    IO.puts("  live_eval.status: #{setup.live_eval_status}")
    IO.puts("  observation.status: #{setup.observation_status}")
    IO.puts("  observation.canary_turn_count: #{setup.canary_turn_count}")
    IO.puts("  observation.min_canary_turns: #{setup.min_canary_turns}")
    IO.puts("  rollback.recommendation: #{setup.rollback_recommendation}")
    IO.puts("  rollback.trigger_codes: #{Enum.join(setup.rollback_trigger_codes, ",")}")
    IO.puts("  audit.status: #{setup.audit_status}")
    IO.puts("  graph_hash: #{setup.graph_hash}")
    IO.puts("  sidecar_hash: #{setup.sidecar_hash}")
    IO.puts("  compiled_hash: #{setup.compiled_hash}")

    :ok
  end

  def print_phase69_default_observe_summary({:ok, summary}),
    do: print_phase69_default_observe_summary(summary)

  def print_phase69_default_observe_summary(%{phase69_default_observe: setup}) do
    IO.puts("Phase 69 default observation summary:")
    IO.puts("  tenant.public_id: #{setup.tenant_public_id}")
    IO.puts("  assistant.public_id: #{setup.assistant_public_id}")
    IO.puts("  workflow.key: #{setup.workflow_key}")
    IO.puts("  workflow.public_id: #{setup.workflow_public_id}")
    IO.puts("  workflow_version.public_id: #{setup.workflow_version_public_id}")
    IO.puts("  workflow_version.number: #{setup.workflow_version_number}")
    IO.puts("  assignment.public_id: #{setup.assignment_public_id || "none"}")
    IO.puts("  runtime.default: #{setup.runtime_default}")
    IO.puts("  default.scope: #{setup.environment}.#{setup.rollout_scope}")
    IO.puts("  deterministic_gate.status: #{setup.deterministic_gate_status}")
    IO.puts("  live_eval.status: #{setup.live_eval_status}")
    IO.puts("  observation.status: #{setup.observation_status}")
    IO.puts("  observation.default_turn_count: #{setup.default_turn_count}")
    IO.puts("  observation.min_default_turns: #{setup.min_default_turns}")
    IO.puts("  rollback.recommendation: #{setup.rollback_recommendation}")
    IO.puts("  rollback.trigger_codes: #{Enum.join(setup.rollback_trigger_codes, ",")}")
    IO.puts("  audit.status: #{setup.audit_status}")
    IO.puts("  graph_hash: #{setup.graph_hash}")
    IO.puts("  sidecar_hash: #{setup.sidecar_hash}")
    IO.puts("  compiled_hash: #{setup.compiled_hash}")

    :ok
  end

  defp ensure_phase68_environment(@phase68_default_environment), do: :ok
  defp ensure_phase68_environment(_environment), do: {:error, :unsupported_environment}

  defp ensure_phase69_default_scope(@phase69_default_rollout_scope), do: :ok
  defp ensure_phase69_default_scope(_rollout_scope), do: {:error, :unsupported_default_scope}

  defp phase68_workflow(%Scope{} = scope) do
    case AgenticWorkflows.list_workflows(scope, key: "planned_tool_answer") do
      [%Workflow{} = workflow | _rest] -> {:ok, workflow}
      [] -> {:error, :workflow_not_found}
    end
  end

  defp phase68_workflow_version(%Scope{} = scope, %Workflow{} = workflow) do
    scope
    |> AgenticWorkflows.list_versions(workflow, validation_status: "valid", limit: 1)
    |> List.first()
    |> case do
      %WorkflowVersion{} = version -> {:ok, version}
      nil -> {:error, :workflow_version_not_found}
    end
  end

  defp phase68_assignment(%RuntimeScope{} = runtime_scope, environment, rollout_scope) do
    case AgenticWorkflows.active_assignment_summary(runtime_scope, @phase68_surface, environment,
           rollout_scope: rollout_scope
         ) do
      {:ok, %Assignment{} = assignment} -> {:ok, assignment}
      {:error, :not_found} -> {:error, :assignment_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_phase68_live_eval(scope, workflow, version, environment, rollout_scope, opts) do
    case latest_phase68_live_eval(scope, workflow, version, environment, rollout_scope) do
      %EvalRun{} = eval_run ->
        {:ok, eval_run, "existing"}

      nil ->
        if Keyword.get(opts, :run, false) == true do
          run_phase68_live_eval(scope, workflow, version, environment, rollout_scope, opts)
        else
          {:ok, nil, "missing"}
        end
    end
  end

  defp phase68_observation_opts(environment, rollout_scope, opts) do
    [
      assistant_surface: @phase68_surface,
      environment: environment,
      rollout_scope: rollout_scope,
      min_canary_turns: Keyword.get(opts, :min_canary_turns, 10),
      max_observation_records: Keyword.get(opts, :max_observation_records, 500)
    ]
  end

  defp phase69_default_observation_opts(environment, rollout_scope, opts) do
    [
      assistant_surface: @phase68_surface,
      environment: environment,
      rollout_scope: rollout_scope,
      min_default_turns: Keyword.get(opts, :min_default_turns, 10),
      max_observation_records: Keyword.get(opts, :max_observation_records, 500)
    ]
  end

  defp maybe_record_phase68_canary_observation(scope, workflow, version, observation_opts, opts) do
    if Keyword.get(opts, :audit, false) == true do
      case AgenticWorkflows.record_canary_observation(scope, workflow, version, observation_opts) do
        {:ok, _event} -> {:ok, "recorded"}
        {:error, _reason} = error -> error
      end
    else
      {:ok, "skipped"}
    end
  end

  defp maybe_record_phase69_default_observation(scope, workflow, version, observation_opts, opts) do
    if Keyword.get(opts, :audit, false) == true do
      case AgenticWorkflows.record_default_observation(scope, workflow, version, observation_opts) do
        {:ok, _event} -> {:ok, "recorded"}
        {:error, _reason} = error -> error
      end
    else
      {:ok, "skipped"}
    end
  end

  defp run_phase68_live_eval(scope, workflow, version, environment, rollout_scope, opts) do
    eval_opts =
      [
        assistant_surface: @phase68_surface,
        environment: environment,
        rollout_scope: rollout_scope,
        allow_live_provider?: true,
        max_cases: Keyword.get(opts, :max_cases),
        origin: Keyword.get(opts, :origin),
        llm_opts: Keyword.get(opts, :llm_opts, [])
      ]
      |> maybe_put_phase68_case_runner(opts)

    AgenticWorkflows.run_eval_suite(
      scope,
      workflow,
      version,
      @phase68_live_eval_suite_ref,
      eval_opts
    )
    |> case do
      {:ok, %EvalRun{} = eval_run} -> {:ok, eval_run, "created"}
      {:error, _reason} = error -> error
    end
  end

  defp maybe_put_phase68_case_runner(eval_opts, opts) do
    case Keyword.get(opts, :case_runner) do
      runner when is_function(runner, 2) -> Keyword.put(eval_opts, :case_runner, runner)
      _other -> eval_opts
    end
  end

  defp latest_phase68_live_eval(scope, workflow, version, environment, rollout_scope) do
    case AgenticWorkflows.latest_eval_run(scope, workflow, version,
           assistant_surface: @phase68_surface,
           environment: environment,
           rollout_scope: rollout_scope,
           suite_ref: @phase68_live_eval_suite_ref,
           runner: @phase68_live_eval_runner,
           status: "completed"
         ) do
      %EvalRun{conclusion: "passed"} = eval_run -> eval_run
      _other -> nil
    end
  end

  defp phase68_live_eval_summary(
         runtime_scope,
         workflow,
         version,
         assignment,
         eval_run,
         eval_status,
         environment,
         rollout_scope
       ) do
    %{
      seed_contract: @phase68_seed_contract,
      tenant_public_id: runtime_scope.tenant_public_id,
      assistant_public_id: runtime_scope.assistant_public_id,
      workflow_key: workflow.key,
      workflow_public_id: workflow.public_id,
      workflow_version_public_id: version.public_id,
      workflow_version_number: version.version_number,
      assignment_public_id: public_id(assignment),
      live_eval_status: eval_status,
      live_eval_public_id: public_id(eval_run),
      live_eval_conclusion: if(eval_run, do: eval_run.conclusion),
      live_eval_runner: @phase68_live_eval_runner,
      environment: environment,
      rollout_scope: rollout_scope,
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash
    }
  end

  defp phase68_canary_observe_summary(
         runtime_scope,
         workflow,
         version,
         observation,
         audit_status,
         environment,
         rollout_scope
       ) do
    rollback = observation["rollback_review"] || %{}
    counts = observation["counts"] || %{}
    gate = observation["deterministic_gate"] || %{}
    live_eval = observation["live_provider_eval"] || %{}
    observation_status = observation["observation"] || %{}

    %{
      seed_contract: @phase68_canary_observe_contract,
      tenant_public_id: runtime_scope.tenant_public_id,
      assistant_public_id: runtime_scope.assistant_public_id,
      workflow_key: workflow.key,
      workflow_public_id: workflow.public_id,
      workflow_version_public_id: version.public_id,
      workflow_version_number: version.version_number,
      assignment_public_id: observation["assignment_public_id"],
      runtime_default: observation["runtime_default"],
      deterministic_gate_status: gate["status"],
      live_eval_status: live_eval["status"],
      observation_status: observation_status["status"],
      canary_turn_count: counts["canary_turn_count"] || 0,
      min_canary_turns: observation_status["min_canary_turns"] || 0,
      rollback_recommendation: rollback["recommendation"],
      rollback_trigger_codes: rollback["trigger_codes"] || [],
      audit_status: audit_status,
      environment: environment,
      rollout_scope: rollout_scope,
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash
    }
  end

  defp phase69_default_observe_summary(
         runtime_scope,
         workflow,
         version,
         observation,
         audit_status,
         environment,
         rollout_scope
       ) do
    rollback = observation["rollback_review"] || %{}
    counts = observation["counts"] || %{}
    gate = observation["deterministic_gate"] || %{}
    live_eval = observation["live_provider_eval"] || %{}
    observation_status = observation["observation"] || %{}

    %{
      seed_contract: @phase69_default_observe_contract,
      tenant_public_id: runtime_scope.tenant_public_id,
      assistant_public_id: runtime_scope.assistant_public_id,
      workflow_key: workflow.key,
      workflow_public_id: workflow.public_id,
      workflow_version_public_id: version.public_id,
      workflow_version_number: version.version_number,
      assignment_public_id: observation["assignment_public_id"],
      runtime_default: observation["runtime_default"],
      deterministic_gate_status: gate["status"],
      live_eval_status: live_eval["status"],
      observation_status: observation_status["status"],
      default_turn_count: counts["default_turn_count"] || 0,
      min_default_turns: observation_status["min_default_turns"] || 0,
      rollback_recommendation: rollback["recommendation"],
      rollback_trigger_codes: rollback["trigger_codes"] || [],
      audit_status: audit_status,
      environment: environment,
      rollout_scope: rollout_scope,
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash
    }
  end

  defp do_phase67_workflow_bootstrap(%Scope{} = scope, %RuntimeScope{} = runtime_scope, opts) do
    environment = phase67_option(opts, :environment, @phase67_default_environment)
    rollout_scope = phase67_option(opts, :rollout_scope, @phase67_default_rollout_scope)
    activate? = Keyword.get(opts, :activate, false) == true
    verify_only? = Keyword.get(opts, :verify_only, false) == true
    bundle = PlannedToolAnswer.source_bundle()

    with :ok <- ensure_phase67_environment(environment),
         {:ok, workflow, workflow_status} <- ensure_phase67_workflow(scope, bundle, verify_only?),
         {:ok, version, version_status} <-
           ensure_phase67_version(scope, workflow, bundle, verify_only?),
         {:ok, eval_run, eval_status} <-
           ensure_phase67_eval(scope, workflow, version, environment, rollout_scope, verify_only?),
         {:ok, gate_decision, gate_status} <-
           ensure_phase67_gate(
             runtime_scope,
             workflow,
             version,
             environment,
             rollout_scope,
             verify_only?
           ),
         {:ok, assignment, assignment_status} <-
           maybe_activate_phase67_assignment(
             runtime_scope,
             version,
             environment,
             rollout_scope,
             activate?
           ) do
      {:ok,
       phase67_summary(
         runtime_scope,
         workflow,
         workflow_status,
         version,
         version_status,
         eval_run,
         eval_status,
         gate_decision,
         gate_status,
         assignment,
         assignment_status,
         environment,
         rollout_scope
       )}
    end
  end

  defp phase67_tenant(opts) do
    case phase67_option(opts, :tenant_public_id, nil) do
      public_id when is_binary(public_id) and public_id != "" ->
        case Tenants.get_tenant_by_public_id(public_id) do
          %Tenant{} = tenant -> {:ok, tenant}
          nil -> {:error, :tenant_not_found}
        end

      _missing ->
        {:error, :tenant_public_id_required}
    end
  end

  defp ensure_phase67_workflow(%Scope{} = scope, bundle, verify_only?) do
    case AgenticWorkflows.list_workflows(scope, key: bundle.workflow_key) do
      [%Workflow{} = workflow | _rest] ->
        {:ok, workflow, "existing"}

      [] when verify_only? ->
        {:error, :workflow_not_found}

      [] ->
        case AgenticWorkflows.create_workflow(scope, PlannedToolAnswer.workflow_attrs()) do
          {:ok, %Workflow{} = workflow} -> {:ok, workflow, "created"}
          {:error, _reason} = error -> error
        end
    end
  end

  defp ensure_phase67_version(%Scope{} = scope, %Workflow{} = workflow, bundle, verify_only?) do
    latest_version =
      scope
      |> AgenticWorkflows.list_versions(workflow, limit: 1)
      |> List.first()

    cond do
      phase67_version_matches?(latest_version, bundle) ->
        {:ok, latest_version, "existing"}

      verify_only? ->
        {:error, :workflow_version_not_found}

      true ->
        attrs = PlannedToolAnswer.version_attrs()

        case AgenticWorkflows.validate_and_create_version(scope, workflow, attrs) do
          {:ok, %WorkflowVersion{} = version} -> {:ok, version, "created"}
          {:error, _reason} = error -> error
        end
    end
  end

  defp phase67_version_matches?(%WorkflowVersion{} = version, bundle) do
    version.validation_status == "valid" and
      version.graph_hash == bundle.graph_hash and
      version.sidecar_hash == bundle.sidecar_hash and
      version.compiled_hash == bundle.compiled_hash
  end

  defp phase67_version_matches?(_version, _bundle), do: false

  defp ensure_phase67_eval(scope, workflow, version, environment, rollout_scope, verify_only?) do
    case latest_phase67_eval(scope, workflow, version, environment, rollout_scope) do
      %EvalRun{} = eval_run ->
        {:ok, eval_run, "existing"}

      nil when verify_only? ->
        {:error, :eval_run_not_found}

      nil ->
        AgenticWorkflows.run_eval_suite(scope, workflow, version, @phase67_eval_suite_ref,
          assistant_surface: @phase67_surface,
          environment: environment,
          rollout_scope: rollout_scope
        )
        |> case do
          {:ok, %EvalRun{} = eval_run} -> {:ok, eval_run, "created"}
          {:error, _reason} = error -> error
        end
    end
  end

  defp latest_phase67_eval(scope, workflow, version, environment, rollout_scope) do
    case AgenticWorkflows.latest_eval_run(scope, workflow, version,
           assistant_surface: @phase67_surface,
           environment: environment,
           rollout_scope: rollout_scope,
           suite_ref: @phase67_eval_suite_ref,
           runner: "deterministic_shadow",
           status: "completed"
         ) do
      %EvalRun{conclusion: "passed"} = eval_run -> eval_run
      _other -> nil
    end
  end

  defp ensure_phase67_gate(
         runtime_scope,
         workflow,
         version,
         environment,
         rollout_scope,
         verify_only?
       ) do
    case latest_phase67_gate(runtime_scope, workflow, version, environment, rollout_scope) do
      %GateDecision{} = gate_decision ->
        {:ok, gate_decision, "existing"}

      nil when verify_only? ->
        {:error, :gate_decision_not_found}

      nil ->
        case AgenticWorkflows.evaluate_activation_gate(runtime_scope, version, @phase67_surface,
               environment: environment,
               rollout_scope: rollout_scope
             ) do
          {:ok, %GateDecision{} = gate_decision} -> {:ok, gate_decision, "created"}
          {:error, _reason} = error -> error
        end
    end
  end

  defp latest_phase67_gate(runtime_scope, workflow, version, environment, rollout_scope) do
    case latest_phase67_gate_query(runtime_scope, workflow, version, environment, rollout_scope) do
      %GateDecision{decision: "passed"} = gate_decision ->
        gate_decision

      _other ->
        nil
    end
  end

  defp latest_phase67_gate_query(
         %RuntimeScope{scope_type: "tenant"} = runtime_scope,
         %Workflow{} = workflow,
         %WorkflowVersion{} = version,
         environment,
         rollout_scope
       ) do
    GateDecision
    |> where([decision], decision.owner_scope_type == "tenant")
    |> where([decision], decision.tenant_id == ^runtime_scope.tenant_id)
    |> where([decision], decision.agentic_workflow_id == ^workflow.id)
    |> where([decision], decision.agentic_workflow_version_id == ^version.id)
    |> where([decision], decision.assistant_surface == @phase67_surface)
    |> where([decision], decision.environment == ^environment)
    |> where([decision], decision.rollout_scope == ^rollout_scope)
    |> order_by([decision], desc: decision.inserted_at, desc: decision.id)
    |> limit(1)
    |> Repo.one()
  end

  defp latest_phase67_gate_query(
         _runtime_scope,
         _workflow,
         _version,
         _environment,
         _rollout_scope
       ),
       do: nil

  defp maybe_activate_phase67_assignment(
         %RuntimeScope{} = runtime_scope,
         %WorkflowVersion{} = version,
         environment,
         rollout_scope,
         true
       ) do
    case AgenticWorkflows.active_assignment_summary(runtime_scope, @phase67_surface, environment,
           rollout_scope: rollout_scope
         ) do
      {:ok, %Assignment{agentic_workflow_version_id: version_id} = assignment}
      when version_id == version.id ->
        {:ok, assignment, "existing"}

      {:ok, %Assignment{}} ->
        activate_phase67_assignment(runtime_scope, version, environment, rollout_scope)

      {:error, :not_found} ->
        activate_phase67_assignment(runtime_scope, version, environment, rollout_scope)

      {:error, _reason} = error ->
        error
    end
  end

  defp maybe_activate_phase67_assignment(
         %RuntimeScope{} = runtime_scope,
         _version,
         environment,
         rollout_scope,
         false
       ) do
    case AgenticWorkflows.active_assignment_summary(runtime_scope, @phase67_surface, environment,
           rollout_scope: rollout_scope
         ) do
      {:ok, %Assignment{} = assignment} -> {:ok, assignment, "already_active"}
      {:error, :not_found} -> {:ok, nil, "not_activated"}
      {:error, _reason} = error -> error
    end
  end

  defp activate_phase67_assignment(runtime_scope, version, environment, rollout_scope) do
    case AgenticWorkflows.activate_version(runtime_scope, version, @phase67_surface,
           environment: environment,
           rollout_scope: rollout_scope,
           activation_reason: "initial",
           metadata: %{
             "source" => @phase67_seed_contract,
             "runtime_adoption_scope" => rollout_scope
           }
         ) do
      {:ok, %Assignment{} = assignment} -> {:ok, assignment, "activated"}
      {:error, _reason} = error -> error
    end
  end

  defp phase67_summary(
         runtime_scope,
         workflow,
         workflow_status,
         version,
         version_status,
         eval_run,
         eval_status,
         gate_decision,
         gate_status,
         assignment,
         assignment_status,
         environment,
         rollout_scope
       ) do
    %{
      seed_contract: @phase67_seed_contract,
      tenant_public_id: runtime_scope.tenant_public_id,
      assistant_public_id: runtime_scope.assistant_public_id,
      workflow_key: workflow.key,
      workflow_public_id: workflow.public_id,
      workflow_status: workflow_status,
      workflow_version_public_id: version.public_id,
      workflow_version_number: version.version_number,
      workflow_version_status: version_status,
      eval_run_public_id: public_id(eval_run),
      eval_run_status: eval_status,
      gate_decision_public_id: public_id(gate_decision),
      gate_decision: if(gate_decision, do: gate_decision.decision),
      gate_decision_status: gate_status,
      assignment_public_id: public_id(assignment),
      assignment_status: assignment_status,
      environment: environment,
      rollout_scope: rollout_scope,
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash,
      activation_status: assignment_status
    }
  end

  defp public_id(%{public_id: public_id}) when is_binary(public_id), do: public_id
  defp public_id(_record), do: nil

  defp phase67_option(opts, key, default) when is_list(opts) do
    opts
    |> Keyword.get(key, default)
    |> normalize_phase67_string(default)
  end

  defp normalize_phase67_string(value, default) when is_binary(value) do
    case String.trim(value) do
      "" -> default
      trimmed -> trimmed
    end
  end

  defp normalize_phase67_string(value, _default), do: value

  defp ensure_phase67_environment(@phase67_default_environment), do: :ok
  defp ensure_phase67_environment(_environment), do: {:error, :unsupported_environment}

  defp seed_model(attrs, now) do
    attrs = model_attrs(attrs, now)

    case Repo.get_by(OpenRouterModel, model_id: attrs.model_id) do
      %OpenRouterModel{} = model ->
        model
        |> OpenRouterModel.changeset(attrs)
        |> Repo.update!()

        %{status: "updated", model_id: attrs.model_id}

      nil ->
        %OpenRouterModel{}
        |> OpenRouterModel.changeset(attrs)
        |> Repo.insert!()

        %{status: "created", model_id: attrs.model_id}
    end
  end

  defp model_attrs(attrs, now) do
    attrs
    |> Map.merge(%{
      status: "validated",
      enabled: true,
      validation_attempt_count: 1,
      currency: "USD",
      capabilities: @strict_capabilities,
      metadata: Map.merge(%{"seeded_from" => @seed_contract}, Map.fetch!(attrs, :metadata)),
      validated_at: now
    })
  end

  defp runtime_openrouter_models do
    openrouter_config =
      @app
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])

    openrouter_config
    |> Keyword.get(:models, [])
    |> List.wrap()
    |> Kernel.++(List.wrap(Keyword.get(openrouter_config, :optional_models, [])))
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp ensure_phase54_organization!(name) do
    attrs = %{
      name: name,
      status: "active",
      kind: "mall",
      metadata: %{"seeded_from" => @phase54_seed_contract},
      settings: %{}
    }

    case first_by(Organization, :name, name) do
      %Organization{} = organization ->
        organization
        |> Organizations.update_organization(attrs)
        |> unwrap!()

      nil ->
        attrs
        |> Organizations.create_organization()
        |> unwrap!()
    end
  end

  defp ensure_phase54_tenant_bundle!(%Organization{} = organization, spec, origin, index) do
    spec = Map.new(spec)
    tenant = ensure_phase54_tenant!(Map.fetch!(spec, :name))
    scope = Tenants.scope_for_tenant(tenant)
    _origin = ensure_tenant_origin!(scope, origin)

    _membership =
      organization
      |> Organizations.add_tenant(tenant, %{
        relationship_type: "member",
        display_order: index,
        metadata: %{"seeded_from" => @phase54_seed_contract}
      })
      |> unwrap!()

    connection = ensure_phase54_connection!(scope, spec)
    products = ensure_phase54_products!(scope, connection, Map.fetch!(spec, :products))

    %{tenant: tenant, scope: scope, connection: connection, product_count: length(products)}
  end

  defp ensure_phase54_tenant!(name) do
    attrs = %{
      name: name,
      status: "active",
      tier: "starter",
      settings: %{"seeded_from" => @phase54_seed_contract}
    }

    case first_by(Tenant, :name, name) do
      %Tenant{} = tenant ->
        tenant
        |> Tenants.update_tenant(attrs)
        |> unwrap!()

      nil ->
        attrs
        |> Tenants.create_tenant()
        |> unwrap!()
    end
  end

  defp ensure_phase56_tenant!(name) do
    attrs = %{
      name: name,
      status: "active",
      tier: "starter",
      settings: %{"seeded_from" => @phase56_seed_contract}
    }

    case first_by(Tenant, :name, name) do
      %Tenant{} = tenant ->
        tenant
        |> Tenants.update_tenant(attrs)
        |> unwrap!()

      nil ->
        attrs
        |> Tenants.create_tenant()
        |> unwrap!()
    end
  end

  defp ensure_organization_origin!(%Organization{} = organization, origin) do
    normalized_origin = normalize_origin!(OrganizationOrigin, origin)

    case Repo.get_by(OrganizationOrigin,
           organization_id: organization.id,
           origin: normalized_origin
         ) do
      %OrganizationOrigin{} = existing ->
        existing
        |> OrganizationOrigin.changeset(%{origin: normalized_origin, status: "active"})
        |> Repo.update!()

      nil ->
        organization
        |> Organizations.add_origin(%{origin: normalized_origin, status: "active"})
        |> unwrap!()
    end
  end

  defp ensure_tenant_origin!(%Scope{} = scope, origin) do
    normalized_origin = normalize_origin!(TenantOrigin, origin)

    case Repo.get_by(TenantOrigin, tenant_id: scope.tenant_id, origin: normalized_origin) do
      %TenantOrigin{} = existing ->
        existing
        |> TenantOrigin.changeset(%{origin: normalized_origin, status: "active"})
        |> Repo.update!()

      nil ->
        scope
        |> Tenants.add_origin(%{origin: normalized_origin, status: "active"})
        |> unwrap!()
    end
  end

  defp ensure_phase54_assistant!(%Organization{} = organization, tenant_bundles) do
    assistant =
      organization
      |> Assistants.ensure_default_organization_assistant()
      |> unwrap!()

    %KnowledgeScope{} = knowledge_scope = Assistants.get_default_knowledge_scope(assistant)

    Enum.each(tenant_bundles, fn %{tenant: tenant} ->
      knowledge_scope
      |> Assistants.add_scope_tenant(tenant.id,
        metadata: %{"seeded_from" => @phase54_seed_contract}
      )
      |> unwrap!()
    end)

    Repo.preload(assistant, :default_knowledge_scope, force: true)
  end

  defp ensure_phase54_widget_settings!(%Organization{} = organization) do
    organization
    |> OrganizationWidget.update_settings(%{
      enabled: true,
      launcher_label: "Asistente IA",
      welcome_message: "Hola, puedo ayudarte a buscar productos en las tiendas conectadas.",
      input_placeholder: "Pregunta por productos",
      suggested_prompts: [
        "Busco zapatos rojos",
        "Que opciones tienen disponibles?"
      ],
      primary_color: "#0F8FA3",
      metadata: %{"seeded_from" => @phase54_seed_contract}
    })
    |> unwrap!()
  end

  defp ensure_phase56_widget_settings!(%Scope{} = scope) do
    {:ok, settings} = Widget.get_or_create_settings(scope)
    metadata = Map.merge(settings.metadata || %{}, %{"seeded_from" => @phase56_seed_contract})

    scope
    |> Widget.update_settings(settings, %{enabled: true, metadata: metadata})
    |> unwrap!()
  end

  defp ensure_phase54_connection!(%Scope{} = scope, spec) do
    source_store_id = Map.fetch!(spec, :source_store_id)

    attrs = %{
      name: "#{Map.fetch!(spec, :name)} catalog",
      provider: "custom",
      source_store_id: source_store_id,
      base_url: Map.fetch!(spec, :base_url),
      status: "active",
      auth_strategy: "bearer",
      credential_hint: "phase54 synthetic credential",
      raw_credential: "phase54-staging-synthetic-token-#{source_store_id}",
      metadata: %{"seeded_from" => @phase54_seed_contract},
      settings: %{}
    }

    case first_connection(scope, "custom", source_store_id) do
      %ConnectionSetting{} = setting ->
        setting
        |> ConnectionSetting.update_changeset(attrs)
        |> Repo.update!()
        |> ConnectionSetting.redact_credential()

      nil ->
        scope
        |> AgenticAssistantPlatformVe.Ecommerce.create_connection_setting(attrs)
        |> unwrap!()
    end
  end

  defp ensure_phase56_connection!(%Scope{} = scope, opts) do
    source_store_id = Keyword.get(opts, :source_store_id, @phase56_default_source_store_id)
    base_url = Keyword.get(opts, :base_url, @phase56_default_base_url)

    public_storefront_base_url =
      opts
      |> Keyword.get(
        :public_storefront_base_url,
        @phase56_default_public_storefront_base_url
      )
      |> normalize_absolute_url!("public storefront base URL")

    runtime_env_var = Keyword.get(opts, :runtime_env_var, @phase56_runtime_env_var)

    attrs = %{
      name: "Spree Store VE staging catalog",
      provider: "spree_store_ve",
      source_store_id: source_store_id,
      base_url: base_url,
      status: "active",
      auth_strategy: "bearer",
      credential_hint: "runtime env #{runtime_env_var}",
      metadata: %{
        "seeded_from" => @phase56_seed_contract,
        "public_storefront_base_url" => public_storefront_base_url
      },
      settings: %{
        "runtime_env_var" => runtime_env_var,
        "receive_timeout" => "15000",
        "connect_timeout" => "5000"
      }
    }

    case first_connection(scope, "spree_store_ve", source_store_id) do
      %ConnectionSetting{} = setting ->
        setting
        |> ConnectionSetting.update_changeset(attrs)
        |> Repo.update!()
        |> ConnectionSetting.redact_credential()

      nil ->
        scope
        |> AgenticAssistantPlatformVe.Ecommerce.create_connection_setting(attrs)
        |> unwrap!()
    end
  end

  defp ensure_phase54_products!(%Scope{} = scope, %ConnectionSetting{} = connection, products) do
    Enum.map(products, fn attrs ->
      product = phase54_product(connection, attrs)

      scope
      |> Catalog.upsert_product(connection, product, enqueue_chunk_index?: false)
      |> unwrap!()
      |> elem(1)
    end)
  end

  defp phase54_product(%ConnectionSetting{} = connection, attrs) do
    attrs = Map.new(attrs)
    external_id = Map.fetch!(attrs, :external_id)

    %Product{
      contract_version: "2026-05-07",
      external_id: external_id,
      variant_ids: ["#{external_id}_default"],
      locale: "es-VE",
      slug: external_id,
      name: Map.fetch!(attrs, :name),
      description: Map.fetch!(attrs, :description),
      sku: String.upcase(external_id),
      categories: Map.get(attrs, :categories, []),
      tags: Map.get(attrs, :tags, []),
      options: [],
      status: "active",
      purchasable: true,
      in_stock: true,
      currency: "USD",
      price_min: Map.fetch!(attrs, :price_min),
      price_max: Map.fetch!(attrs, :price_max),
      popularity_score: "0.0",
      updated_at: ~U[2026-06-15 00:00:00Z],
      checksum: "sha256:#{external_id}:#{@phase54_seed_contract}",
      url: connection.base_url <> "/products/" <> external_id,
      image_urls: [],
      metadata: %{"seeded_from" => @phase54_seed_contract}
    }
  end

  defp maybe_create_phase54_widget_token(%Organization{} = organization, opts) do
    if Keyword.get(opts, :reveal_widget_token?, false) do
      timestamp = DateTime.utc_now(:second) |> DateTime.to_iso8601()

      organization
      |> OrganizationWidget.create_key(%{
        name: "Phase 54 staging widget #{timestamp}",
        metadata: %{"seeded_from" => @phase54_seed_contract}
      })
      |> unwrap!()
      |> then(fn %{widget_key: widget_key, raw_token: raw_token} ->
        %{
          status: "created",
          token_prefix: widget_key.token_prefix,
          raw_token: raw_token
        }
      end)
    else
      existing_count =
        organization
        |> OrganizationWidget.list_keys(status: "active")
        |> length()

      %{status: "not_generated", active_key_count: existing_count}
    end
  end

  defp phase56_token_summary(%Scope{} = scope, token_type, true) do
    timestamp = DateTime.utc_now(:second) |> DateTime.to_iso8601()
    name = "Phase 56 #{token_type} #{timestamp}"

    scope
    |> ApiKeys.create_key(token_type, %{name: name})
    |> unwrap!()
    |> then(fn %{api_key: api_key, raw_token: raw_token} ->
      %{
        status: "created",
        active_key_count: active_key_count(scope, token_type),
        token_prefix: api_key.token_prefix,
        raw_token: raw_token
      }
    end)
  end

  defp phase56_token_summary(%Scope{} = scope, token_type, false) do
    %{status: "not_generated", active_key_count: active_key_count(scope, token_type)}
  end

  defp maybe_print_phase54_widget_token(%{raw_token: raw_token}) when is_binary(raw_token) do
    IO.puts("  widget_token.raw_token: #{raw_token}")
  end

  defp maybe_print_phase54_widget_token(%{active_key_count: count}) do
    IO.puts("  widget_token.active_key_count: #{count}")
    IO.puts("  widget_token.raw_token: not generated; rerun with explicit reveal if needed")
  end

  defp maybe_print_phase56_token(label, %{raw_token: raw_token}) when is_binary(raw_token) do
    IO.puts("  #{label}.raw_token: #{raw_token}")
  end

  defp maybe_print_phase56_token(label, %{active_key_count: count}) do
    IO.puts("  #{label}.active_key_count: #{count}")
    IO.puts("  #{label}.raw_token: not generated; rerun with explicit reveal if needed")
  end

  defp active_key_count(%Scope{} = scope, token_type) do
    scope
    |> ApiKeys.list_keys(token_type: token_type, status: "active")
    |> length()
  end

  defp phase56_product_count(%Scope{} = scope) do
    AgenticAssistantPlatformVe.Catalog.ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> Repo.aggregate(:count)
  end

  defp phase56_product_count(%Scope{} = scope, catalog_status) do
    AgenticAssistantPlatformVe.Catalog.ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> where([product], product.catalog_status == ^catalog_status)
    |> Repo.aggregate(:count)
  end

  defp first_by(schema, field, value) do
    schema
    |> where([record], field(record, ^field) == ^value)
    |> order_by([record], asc: record.id)
    |> limit(1)
    |> Repo.one()
  end

  defp first_connection(%Scope{} = scope, provider, source_store_id) do
    ConnectionSetting
    |> where([setting], setting.tenant_id == ^scope.tenant_id)
    |> where([setting], setting.provider == ^provider)
    |> where([setting], setting.source_store_id == ^source_store_id)
    |> order_by([setting], asc: setting.id)
    |> limit(1)
    |> Repo.one()
  end

  defp normalize_origin!(schema, origin) do
    case schema.normalize_origin(origin) do
      {:ok, normalized_origin} -> normalized_origin
      :error -> raise ArgumentError, "invalid staging origin"
    end
  end

  defp normalize_absolute_url!(value, label) when is_binary(value) do
    value = value |> String.trim() |> String.trim_trailing("/")
    uri = URI.parse(value)

    if uri.scheme in ["http", "https"] and is_binary(uri.host) and uri.host != "" do
      value
    else
      raise ArgumentError, "invalid #{label}"
    end
  end

  defp normalize_absolute_url!(_value, label), do: raise(ArgumentError, "invalid #{label}")

  defp unwrap!({:ok, value}), do: value
  defp unwrap!({:error, reason}), do: raise(format_error(reason))

  defp utc_now, do: DateTime.utc_now(:second)

  defp format_error(%Ecto.Changeset{} = changeset) do
    "Seed changeset failed for #{inspect(changeset.data.__struct__)}: #{inspect(changeset.errors)}"
  end

  defp format_error(reason), do: "Seed failed: #{inspect(reason)}"
end
