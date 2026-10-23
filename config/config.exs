# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# The project owns traces; third-party raw-content exporters stay disabled.
config :req_llm, redact_context: true, debug: false
config :beam_weaver, weave_scope: [endpoint: nil, api_key: nil], tracing: [exporter: nil]

config :phoenix, :filter_parameters, [
  "password",
  "token",
  "secret",
  "code",
  "state",
  "nonce",
  "verifier",
  "credential",
  "authorization",
  "assertion",
  "message",
  "content",
  "prompt",
  "instructions",
  "input",
  "output",
  "arguments",
  "context",
  "metadata",
  "query",
  "q"
]

config :agentic_assistant_platform_ve,
  ecto_repos: [AgenticAssistantPlatformVe.Repo],
  generators: [timestamp_type: :utc_datetime]

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo,
  types: AgenticAssistantPlatformVe.PostgrexTypes,
  # Query parameters contain retained content; scoped telemetry supplies diagnostics.
  log: false

config :agentic_assistant_platform_ve, Oban,
  repo: AgenticAssistantPlatformVe.Repo,
  queues: [
    agents: 55,
    agent_children: 10,
    runtime_maintenance: 2,
    default: 10,
    agent_memory: 2,
    chat: 10,
    catalog: 5,
    embeddings: 2,
    llm_validation: 2,
    summaries: 2,
    usage: 5
  ],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", AgenticAssistantPlatformVe.RateLimitPruneWorker, queue: :usage},
       {"5 2 * * *", AgenticAssistantPlatformVe.Usage.Workers.DailyRollupWorker, queue: :usage},
       {"20 2 * * *", AgenticAssistantPlatformVe.Chat.Workers.RetentionWorker, queue: :usage},
       {"40 2 * * *", AgenticAssistantPlatformVe.Usage.Workers.PruneWorker, queue: :usage},
       {"50 2 * * *", AgenticAssistantPlatformVe.RAG.Workers.PruneTracesWorker, queue: :usage},
       {"15 * * * *", AgenticAssistantPlatformVe.Workers.PruneAgentTraceContentWorker,
        queue: :runtime_maintenance},
       {"0 3 * * *", AgenticAssistantPlatformVe.Integrations.Workers.PruneEventsWorker,
        queue: :usage},
       {"10 3 * * *", AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker,
        queue: :usage}
     ]}
  ]

config :agentic_assistant_platform_ve, :agent_memory,
  derivation: [
    enabled: true,
    max_events: 24,
    max_input_tokens: 1_800,
    max_output_tokens: 900,
    retention_days: 30
  ],
  validation: [
    enabled: true,
    max_output_tokens: 900,
    retention_days: 30
  ],
  summary: [
    enabled: true,
    async_min_events: 2,
    max_events: 80
  ],
  dream: [
    enabled: true,
    delay_seconds: 60,
    max_observations: 120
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

config :agentic_assistant_platform_ve, :chat,
  recent_message_retention_days: 30,
  max_user_message_characters: 1_500,
  max_assistant_message_characters: 2_000,
  widget_turn_deadline_ms: 110_000

config :agentic_assistant_platform_ve, :retention,
  chat_message_retention_days: 30,
  usage_event_retention_days: 90,
  retrieval_trace_retention_days: 30,
  structured_output_audit_retention_days: 7,
  provider_path_event_retention_days: 7,
  attempt_io_audit_retention_days: 7,
  integration_event_retention_days: 90

config :agentic_assistant_platform_ve, :rate_limit,
  clean_period: :timer.minutes(1),
  key_older_than: :timer.hours(1)

config :agentic_assistant_platform_ve, :widget_rate_limits,
  session_create: [scale: :timer.minutes(1), limit: 10],
  session_snapshot: [scale: :timer.minutes(1), limit: 60],
  message_create: [scale: :timer.minutes(1), limit: 30],
  message_stream: [scale: :timer.minutes(1), limit: 30],
  message_session: [scale: :timer.minutes(1), limit: 10],
  message_tenant: [scale: :timer.minutes(1), limit: 120],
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
  render_errors: [
    formats: [
      html: AgenticAssistantPlatformVeWeb.ErrorHTML,
      json: AgenticAssistantPlatformVeWeb.ErrorJSON
    ],
    layout: false
  ],
  pubsub_server: AgenticAssistantPlatformVe.PubSub,
  live_view: [signing_salt: "tQw0DmIf"]

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Mailer,
  adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  agentic_assistant_platform_ve: [
    args:
      ~w(js/app.js js/widget_loader.ts js/widget_frame.ts js/admin_assistant_frame.ts --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.12",
  version_check: false,
  path: Path.expand("../assets/node_modules/.bin/tailwindcss", __DIR__),
  agentic_assistant_platform_ve: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ],
  agentic_assistant_platform_ve_widget: [
    args: ~w(
      --input=assets/css/widget.css
      --output=priv/static/assets/css/widget.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id, :debug_session_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
