import Config

# Force using SSL in production. This also sets the "strict-security-transport" header,
# known as HSTS. If you have a health check endpoint, you may want to exclude it below.
# Note `:force_ssl` is required to be set at compile-time.
#
# Raw IP:PORT staging intentionally disables this at image build time with
# PHX_FORCE_SSL=false. Future domain/TLS deployments should keep the default.
if System.get_env("PHX_FORCE_SSL", "true") in ~w(true 1 yes) do
  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
    force_ssl: [
      rewrite_on: [:x_forwarded_proto],
      exclude: [
        # paths: ["/health"],
        hosts: ["localhost", "127.0.0.1"]
      ]
    ]
end

# Do not print debug messages in production
config :logger, level: :info

# Runtime production configuration, including reading
# of environment variables, is done on config/runtime.exs.
