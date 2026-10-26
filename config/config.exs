# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# Provider credentials are resolved explicitly for each tenant connection.
config :req_llm, load_dotenv: false, redact_context: true

# Native graph/model/tool capture is disabled before the library's trace store.
config :beam_weaver, :tracing, enabled: false, exporter: BeamWeaver.Tracing.Exporters.Noop

config :agentic_assistant_platform_ve,
  ecto_repos: [AgenticAssistantPlatformVe.Repo],
  generators: [timestamp_type: :utc_datetime]

config :mime, :types, %{
  "text/vnd.mermaid" => ["mmd", "mermaid"]
}

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo,
  types: AgenticAssistantPlatformVe.PostgrexTypes

config :agentic_assistant_platform_ve, Oban,
  repo: AgenticAssistantPlatformVe.Repo,
  queues: [
    chat: [limit: 10],
    catalog: 5,
    embeddings: 2,
    provider_refresh: 2,
    usage: 5
  ],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", AgenticAssistantPlatformVe.Chat.Workers.RecoveryWorker, queue: :usage},
       {"5 2 * * *", AgenticAssistantPlatformVe.Usage.Workers.DailyRollupWorker, queue: :usage},
       {"20 2 * * *", AgenticAssistantPlatformVe.Chat.Workers.RetentionWorker, queue: :usage},
       {"40 2 * * *", AgenticAssistantPlatformVe.Usage.Workers.PruneWorker, queue: :usage},
       {"50 2 * * *", AgenticAssistantPlatformVe.RAG.Workers.PruneTracesWorker, queue: :usage},
       {"0 3 * * *", AgenticAssistantPlatformVe.Integrations.Workers.PruneEventsWorker,
        queue: :usage}
     ]}
  ]

config :agentic_assistant_platform_ve, :providers,
  concurrency: [global_limit: 50, per_tenant_limit: 5],
  provider_pacing: [
    enabled: true,
    default_min_gap_ms: 0,
    cooldown: [fallback_ms: 30_000, max_ms: 120_000],
    providers: [openrouter: [min_gap_ms: 1_100]]
  ]

config :agentic_assistant_platform_ve, :rag,
  top_k: 5,
  use_chunks: true,
  embedding_provider: :local,
  embedding_model: "local:hash-v1",
  embedding_dimensions: 384,
  embedding_providers: [
    local: AgenticAssistantPlatformVe.RAG.Embeddings.Providers.LocalHash,
    bumblebee: AgenticAssistantPlatformVe.RAG.Embeddings.Providers.Bumblebee
  ],
  max_embedding_text_characters: 2_000,
  max_chunks_per_product: 2,
  minimum_sufficient_evidence_score: 0.35,
  retrieval_weights: %{
    dense: 0.55,
    sparse: 0.30,
    business: 0.10,
    freshness_stock: 0.05
  },
  retrieval_cache: [
    enabled: true,
    ttl_ms: 60_000,
    table: :agentic_assistant_platform_ve_rag_cache
  ],
  bumblebee: [
    enabled: false,
    model_id: "sentence-transformers/all-MiniLM-L6-v2",
    serving_name: AgenticAssistantPlatformVe.RAG.Embeddings.Serving,
    batch_size: 8,
    batch_timeout: 50,
    sequence_length: 128,
    timeout: 10_000,
    output_attribute: :hidden_state,
    output_pool: :mean_pooling,
    embedding_processor: :l2_norm,
    defn_options: [compiler: EXLA]
  ]

config :agentic_assistant_platform_ve, :retention,
  chat_message_retention_days: 7,
  stale_session_retention_days: 7,
  usage_event_retention_days: 90,
  retrieval_trace_retention_days: 30,
  integration_event_retention_days: 90

config :agentic_assistant_platform_ve, :rate_limit,
  clean_period: :timer.minutes(1),
  key_older_than: :timer.hours(1)

config :agentic_assistant_platform_ve, :widget_rate_limits,
  session_create: [scale: :timer.minutes(1), limit: 10],
  session_snapshot: [scale: :timer.minutes(1), limit: 60],
  message_create: [scale: :timer.minutes(1), limit: 30],
  message_stream: [scale: :timer.minutes(1), limit: 30],
  auth_failure: [scale: :timer.minutes(1), limit: 5]

config :sentry,
  before_send: {AgenticAssistantPlatformVe.Sentry, :before_send},
  body_scrubber: &AgenticAssistantPlatformVe.Sentry.scrub/1,
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()]

config :agentic_assistant_platform_ve, :integration_webhooks, timestamp_tolerance_seconds: 300

config :agentic_assistant_platform_ve,
       :ecommerce_provider,
       AgenticAssistantPlatformVe.Ecommerce.HttpClient

# Configure the endpoint
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [formats: [json: AgenticAssistantPlatformVeWeb.ErrorJSON], layout: false],
  pubsub_server: AgenticAssistantPlatformVe.PubSub

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id, :debug_session_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
