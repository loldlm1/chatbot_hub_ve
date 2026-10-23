import Config

config :agentic_assistant_platform_ve, :allow_provider_test_credentials, true

pg_host = System.get_env("PGHOST", "/var/run/postgresql")
cluster_database = System.get_env("AGENT_RUNTIME_CLUSTER_TEST_DATABASE_NAME")

if cluster_database &&
     cluster_database not in [
       "agentic_assistant_platform_ve_test_codex_agent_cluster",
       "agentic_assistant_platform_ve_test_codex_agent_capacity"
     ],
   do: raise("agent cluster tests require an explicitly owned test database")

database_config =
  [
    username: System.get_env("PGUSER", "postgres"),
    database:
      cluster_database ||
        "agentic_assistant_platform_ve_test#{System.get_env("MIX_TEST_PARTITION")}",
    pool: if(cluster_database, do: DBConnection.ConnectionPool, else: Ecto.Adapters.SQL.Sandbox),
    pool_size: System.schedulers_online() * 2
  ]
  |> Keyword.merge(
    if String.starts_with?(pg_host, "/") do
      [socket_dir: pg_host]
    else
      [hostname: pg_host]
    end
  )
  |> Keyword.merge(
    if password = System.get_env("PGPASSWORD") do
      [password: password]
    else
      []
    end
  )

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo, database_config

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "XhAMEco7rBif7ZQ/8BhyLS2JhGt+PPBwLKM2wSudOeMVRcmx3rbsZxd2NdLnoM52",
  server: false

# In test we don't send emails
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Mailer,
  adapter: Swoosh.Adapters.Test

config :agentic_assistant_platform_ve, Oban, testing: :manual

config :agentic_assistant_platform_ve,
  token_digest_secret: "test-token-digest-secret-for-hmac-only"

config :agentic_assistant_platform_ve, :provider_system_env_enabled, false

config :agentic_assistant_platform_ve, :llm,
  provider_pacing: [
    enabled: false
  ]

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Vault,
  key: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

config :agentic_assistant_platform_ve,
       :ecommerce_provider,
       AgenticAssistantPlatformVe.Ecommerce.MockProvider

config :bcrypt_elixir, log_rounds: 1

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
