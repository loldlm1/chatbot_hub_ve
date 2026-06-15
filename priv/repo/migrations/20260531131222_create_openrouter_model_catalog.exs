defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateOpenRouterModelCatalog do
  use Ecto.Migration

  @status_values ~w(pending_validation validating validated validation_failed discarded disabled)
  @validation_run_status_values ~w(validating validated validation_failed discarded)

  def up do
    create table(:open_router_models) do
      add :model_id, :string, null: false
      add :label, :string
      add :status, :string, null: false, default: "pending_validation"
      add :enabled, :boolean, null: false, default: true
      add :catalog_position, :integer, null: false
      add :validation_attempt_count, :integer, null: false, default: 0
      add :prompt_micros_per_million, :integer
      add :completion_micros_per_million, :integer
      add :currency, :string, null: false, default: "USD"
      add :context_length, :integer
      add :max_completion_tokens, :integer
      add :capabilities, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :last_synced_at, :utc_datetime
      add :validated_at, :utc_datetime
      add :disabled_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:open_router_models, [:model_id],
             name: :open_router_models_model_id_index
           )

    create index(:open_router_models, [:status, :enabled, :catalog_position],
             name: :open_router_models_status_enabled_position_index
           )

    create constraint(:open_router_models, :open_router_models_status_check,
             check: "status IN (#{quoted_values(@status_values)})"
           )

    create constraint(:open_router_models, :open_router_models_catalog_position_check,
             check: "catalog_position > 0"
           )

    create constraint(:open_router_models, :open_router_models_attempt_count_check,
             check: "validation_attempt_count >= 0"
           )

    create constraint(:open_router_models, :open_router_models_pricing_check,
             check: """
             (prompt_micros_per_million IS NULL OR prompt_micros_per_million >= 0)
             AND (completion_micros_per_million IS NULL OR completion_micros_per_million >= 0)
             AND (context_length IS NULL OR context_length > 0)
             AND (max_completion_tokens IS NULL OR max_completion_tokens > 0)
             """
           )

    create table(:open_router_provider_endpoints) do
      add :open_router_model_id, references(:open_router_models, on_delete: :delete_all),
        null: false

      add :provider_slug, :string, null: false
      add :provider_tag, :string
      add :provider_name, :string
      add :endpoint_id, :string
      add :status, :string
      add :supported_parameters, {:array, :string}, null: false, default: []
      add :prompt_micros_per_million, :integer
      add :completion_micros_per_million, :integer
      add :context_length, :integer
      add :max_completion_tokens, :integer
      add :latency_p50_ms, :integer
      add :latency_p90_ms, :integer
      add :throughput_p50_tokens_per_second, :decimal, precision: 12, scale: 4
      add :throughput_p90_tokens_per_second, :decimal, precision: 12, scale: 4
      add :uptime_percent, :decimal, precision: 8, scale: 4
      add :weighted_score, :decimal, precision: 8, scale: 4
      add :eligible, :boolean, null: false, default: false
      add :eligibility_reason, :string
      add :metadata_sha256, :string
      add :metadata_snapshot, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:open_router_provider_endpoints, [:open_router_model_id, :provider_slug],
             name: :open_router_provider_endpoints_model_provider_index
           )

    create index(:open_router_provider_endpoints, [:open_router_model_id, :eligible],
             name: :open_router_provider_endpoints_model_eligible_index
           )

    create index(:open_router_provider_endpoints, [:provider_slug],
             name: :open_router_provider_endpoints_provider_slug_index
           )

    create constraint(
             :open_router_provider_endpoints,
             :open_router_provider_endpoints_pricing_check,
             check: """
             (prompt_micros_per_million IS NULL OR prompt_micros_per_million >= 0)
             AND (completion_micros_per_million IS NULL OR completion_micros_per_million >= 0)
             AND (context_length IS NULL OR context_length > 0)
             AND (max_completion_tokens IS NULL OR max_completion_tokens > 0)
             """
           )

    create constraint(
             :open_router_provider_endpoints,
             :open_router_provider_endpoints_metrics_check,
             check: """
             (latency_p50_ms IS NULL OR latency_p50_ms >= 0)
             AND (latency_p90_ms IS NULL OR latency_p90_ms >= 0)
             AND (throughput_p50_tokens_per_second IS NULL OR throughput_p50_tokens_per_second >= 0)
             AND (throughput_p90_tokens_per_second IS NULL OR throughput_p90_tokens_per_second >= 0)
             AND (uptime_percent IS NULL OR uptime_percent >= 0)
             AND (uptime_percent IS NULL OR uptime_percent <= 100)
             AND (weighted_score IS NULL OR weighted_score >= 0)
             """
           )

    create table(:open_router_model_validation_runs) do
      add :open_router_model_id, references(:open_router_models, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :nilify_all)
      add :attempt_number, :integer, null: false
      add :status, :string, null: false
      add :step_summaries, :map, null: false, default: fragment("'{}'::jsonb")
      add :safe_failure_code, :string
      add :safe_failure_message, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :started_at, :utc_datetime, null: false
      add :completed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :open_router_model_validation_runs,
             [:open_router_model_id, :attempt_number],
             name: :open_router_model_validation_runs_model_attempt_index
           )

    create index(:open_router_model_validation_runs, [:status, :started_at],
             name: :open_router_model_validation_runs_status_started_at_index
           )

    create constraint(
             :open_router_model_validation_runs,
             :open_router_model_validation_runs_status_check,
             check: "status IN (#{quoted_values(@validation_run_status_values)})"
           )

    create constraint(
             :open_router_model_validation_runs,
             :open_router_model_validation_runs_attempt_number_check,
             check: "attempt_number > 0"
           )

    seed_initial_openrouter_models()
  end

  def down do
    drop table(:open_router_model_validation_runs)
    drop table(:open_router_provider_endpoints)
    drop table(:open_router_models)
  end

  defp seed_initial_openrouter_models do
    execute("""
    INSERT INTO open_router_models (
      model_id,
      label,
      status,
      enabled,
      catalog_position,
      validation_attempt_count,
      prompt_micros_per_million,
      completion_micros_per_million,
      currency,
      context_length,
      max_completion_tokens,
      capabilities,
      metadata,
      validated_at,
      inserted_at,
      updated_at
    )
    VALUES
      ('openai/gpt-5.4-nano', 'OpenRouter GPT 5.4 Nano', 'validated', TRUE, 1, 1, 200000, 1250000, 'USD', 400000, 128000, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('openai/gpt-oss-120b', 'OpenRouter GPT OSS 120B', 'validated', TRUE, 2, 1, 39000, 180000, 'USD', 131072, NULL, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('openai/gpt-oss-20b', 'OpenRouter GPT OSS 20B', 'validated', TRUE, 3, 1, 30000, 140000, 'USD', 131072, 131072, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('deepseek/deepseek-v4-flash', 'OpenRouter DeepSeek V4 Flash', 'validated', TRUE, 4, 1, 100000, 200000, 'USD', 1048576, 16384, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('minimax/minimax-m2.7', 'OpenRouter MiniMax M2.7', 'validated', TRUE, 5, 1, 260000, 1200000, 'USD', 204800, NULL, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('google/gemini-3.1-flash-lite', 'OpenRouter Gemini 3.1 Flash Lite', 'validated', TRUE, 6, 1, 250000, 1500000, 'USD', 1048576, 65536, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('google/gemma-4-26b-a4b-it', 'OpenRouter Gemma 4 26B A4B', 'validated', TRUE, 7, 1, 60000, 330000, 'USD', 131072, NULL, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW()),
      ('google/gemma-4-31b-it', 'OpenRouter Gemma 4 31B', 'validated', TRUE, 8, 1, 130000, 380000, 'USD', 131072, NULL, #{strict_capabilities()}, '{"seeded_from":"static_model_catalog","route_type":"paid"}'::jsonb, NOW(), NOW(), NOW())
    ON CONFLICT (model_id) DO UPDATE SET
      label = EXCLUDED.label,
      status = EXCLUDED.status,
      enabled = EXCLUDED.enabled,
      catalog_position = EXCLUDED.catalog_position,
      prompt_micros_per_million = EXCLUDED.prompt_micros_per_million,
      completion_micros_per_million = EXCLUDED.completion_micros_per_million,
      currency = EXCLUDED.currency,
      context_length = EXCLUDED.context_length,
      max_completion_tokens = EXCLUDED.max_completion_tokens,
      capabilities = EXCLUDED.capabilities,
      metadata = EXCLUDED.metadata,
      validated_at = COALESCE(open_router_models.validated_at, EXCLUDED.validated_at),
      updated_at = NOW()
    """)
  end

  defp strict_capabilities do
    "'{\"reasoning\":true,\"tools\":true,\"tool_choice\":true,\"structured_outputs\":true,\"response_format\":true}'::jsonb"
  end

  defp quoted_values(values) do
    values
    |> Enum.map(&"'#{&1}'")
    |> Enum.join(", ")
  end
end
