import Config

pg_host = System.get_env("PGHOST", "/var/run/postgresql")

database_config =
  [
    username: System.get_env("PGUSER", "postgres"),
    database: System.get_env("PGDATABASE", "agentic_assistant_platform_ve_dev"),
    stacktrace: true,
    show_sensitive_data_on_connection_error: false,
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10"))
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
config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo, database_config

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Vault,
  key: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}],
  check_origin: false,
  code_reloader: true,
  debug_errors: false,
  secret_key_base: "L+wPlHejFB56XnUKDu//myRcXomDv/bXDyhUYtxbDPY0OnB2EqQBkK+S2vAJFEQd"

# Do not include metadata nor timestamps in development logs
config :logger, :default_formatter, format: "[$level] $message\n"

# Set a higher stacktrace during development. Avoid configuring such
# in production as building large stacktraces may be expensive.
config :phoenix, :stacktrace_depth, 20

# Initialize plugs at runtime for faster development compilation
config :phoenix, :plug_init_mode, :runtime
