# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :chatbot_hub_ve,
  ecto_repos: [ChatbotHubVe.Repo],
  generators: [timestamp_type: :utc_datetime]

config :chatbot_hub_ve, ChatbotHubVe.Repo, types: ChatbotHubVe.PostgrexTypes

config :chatbot_hub_ve, Oban,
  repo: ChatbotHubVe.Repo,
  queues: [
    default: 10,
    chat: 10,
    catalog: 5,
    embeddings: 2,
    summaries: 2,
    usage: 5
  ],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7}
  ]

config :chatbot_hub_ve, :llm,
  default_provider: :fake,
  default_model: "fake:test",
  providers: [fake: ChatbotHubVe.LLM.Providers.Fake],
  max_input_characters: 1_500,
  max_output_tokens: 240,
  max_attempts: 2

config :chatbot_hub_ve, :rag,
  top_k: 5,
  embedding_provider: :local,
  embedding_model: "local:hash-v1",
  embedding_dimensions: 384,
  embedding_providers: [local: ChatbotHubVe.RAG.Embeddings.Providers.LocalHash],
  max_embedding_text_characters: 2_000

config :chatbot_hub_ve, :chat,
  recent_message_retention_days: 7,
  max_user_message_characters: 1_500,
  max_assistant_message_characters: 1_200

config :chatbot_hub_ve, :rate_limit,
  clean_period: :timer.minutes(1),
  key_older_than: :timer.hours(1)

config :chatbot_hub_ve, :widget_rate_limits,
  session_create: [scale: :timer.minutes(1), limit: 10],
  message_create: [scale: :timer.minutes(1), limit: 30],
  auth_failure: [scale: :timer.minutes(1), limit: 5]

config :chatbot_hub_ve, :ecommerce_provider, ChatbotHubVe.Ecommerce.HttpClient

# Configure the endpoint
config :chatbot_hub_ve, ChatbotHubVeWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ChatbotHubVeWeb.ErrorHTML, json: ChatbotHubVeWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: ChatbotHubVe.PubSub,
  live_view: [signing_salt: "tQw0DmIf"]

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :chatbot_hub_ve, ChatbotHubVe.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  chatbot_hub_ve: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.12",
  chatbot_hub_ve: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
