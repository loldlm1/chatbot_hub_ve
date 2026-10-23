import Config

config :agentic_assistant_platform_ve,
       :widget_trusted_proxies,
       System.get_env("WIDGET_TRUSTED_PROXY_CIDRS", "")
       |> String.split(",", trim: true)
       |> Enum.map(&String.trim/1)

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/agentic_assistant_platform_ve start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
port = String.to_integer(System.get_env("PORT", "4000"))

if callback_port = System.get_env("ASSISTANT_OAUTH_LOOPBACK_PORT") do
  case Integer.parse(callback_port) do
    {value, ""} when value in 1024..65535 ->
      config :agentic_assistant_platform_ve, :oauth_loopback_port, value

    _ ->
      raise "ASSISTANT_OAUTH_LOOPBACK_PORT must be a local port from 1024 to 65535"
  end
end

if System.get_env("PHX_SERVER") do
  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint, server: true
end

config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint, http: [port: port]

if token_digest_secret = System.get_env("TOKEN_DIGEST_SECRET") do
  config :agentic_assistant_platform_ve, :token_digest_secret, token_digest_secret
end

if config_env() != :test do
  if credentials_key = System.get_env("AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY") do
    config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Vault, key: credentials_key
  end
end

if config_env() != :test do
  parse_csv = fn value ->
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  parse_float = fn
    value when is_binary(value) ->
      case Float.parse(value) do
        {price, ""} when price >= 0 -> price
        _other -> nil
      end

    _value ->
      nil
  end

  parse_positive_integer = fn
    value when is_binary(value) ->
      case Integer.parse(value) do
        {integer, ""} when integer > 0 -> integer
        _other -> nil
      end

    _value ->
      nil
  end

  parse_nonnegative_integer = fn
    value when is_binary(value) ->
      case Integer.parse(value) do
        {integer, ""} when integer >= 0 -> integer
        _other -> nil
      end

    _value ->
      nil
  end

  valid_provider_profile = fn
    "capability_only" -> "none"
    "capability_throughput_price" -> "weighted"
    value when value in ["none", "weighted"] -> value
    _value -> nil
  end

  llm_config = Application.get_env(:agentic_assistant_platform_ve, :llm, [])
  openrouter_config = Keyword.get(llm_config, :openrouter, [])

  openrouter_config =
    openrouter_config
    |> then(fn config ->
      case System.get_env("OPENROUTER_API_KEY") do
        value when is_binary(value) and value != "" -> Keyword.put(config, :api_key, value)
        _other -> config
      end
    end)
    |> then(fn config ->
      case System.get_env("OPENROUTER_MODELS") do
        value when is_binary(value) -> Keyword.put(config, :models, parse_csv.(value))
        _other -> config
      end
    end)
    |> then(fn config ->
      case System.get_env("OPENROUTER_OPTIONAL_MODELS") do
        value when is_binary(value) -> Keyword.put(config, :optional_models, parse_csv.(value))
        _other -> config
      end
    end)
    |> then(fn config ->
      case parse_positive_integer.(System.get_env("OPENROUTER_MAX_COMPLETION_TOKENS")) do
        value when is_integer(value) -> Keyword.put(config, :max_completion_tokens, value)
        _other -> config
      end
    end)
    |> then(fn config ->
      prompt_price = parse_float.(System.get_env("OPENROUTER_MAX_PROMPT_PRICE"))
      completion_price = parse_float.(System.get_env("OPENROUTER_MAX_COMPLETION_PRICE"))

      if is_float(prompt_price) and is_float(completion_price) do
        provider_config = Keyword.get(config, :provider, %{})
        max_price = %{prompt: prompt_price, completion: completion_price}
        Keyword.put(config, :provider, Map.put(provider_config, :max_price, max_price))
      else
        config
      end
    end)
    |> then(fn config ->
      provider_config = Keyword.get(config, :provider, %{})

      provider_config =
        [
          System.get_env("OPENROUTER_PROVIDER_PROFILE"),
          System.get_env("OPENROUTER_PROVIDER_STRATEGY")
        ]
        |> Enum.find_value(&valid_provider_profile.(&1))
        |> case do
          profile when is_binary(profile) -> Map.put(provider_config, :profile, profile)
          _other -> provider_config
        end

      provider_config =
        case System.get_env("OPENROUTER_DATA_COLLECTION") do
          value when value in ["allow", "deny"] ->
            Map.put(provider_config, :data_collection, value)

          _other ->
            provider_config
        end

      Keyword.put(config, :provider, provider_config)
    end)
    |> then(fn config ->
      case System.get_env("OPENROUTER_PROVIDER_IGNORES") do
        value when is_binary(value) ->
          Keyword.put(config, :provider_ignores, %{"*" => parse_csv.(value)})

        _other ->
          config
      end
    end)

  config :agentic_assistant_platform_ve,
         :llm,
         llm_config
         |> Keyword.put(:openrouter, openrouter_config)
         |> then(fn config ->
           budget_config = Keyword.get(config, :budget, [])

           budget_config =
             case parse_nonnegative_integer.(System.get_env("LLM_MAX_COST_PER_MESSAGE_MICROS")) do
               value when is_integer(value) ->
                 Keyword.put(budget_config, :max_cost_per_message_micros, value)

               _other ->
                 budget_config
             end

           budget_config =
             case parse_nonnegative_integer.(
                    System.get_env("LLM_MAX_DAILY_COST_PER_TENANT_MICROS")
                  ) do
               value when is_integer(value) ->
                 Keyword.put(budget_config, :max_daily_cost_per_tenant_micros, value)

               _other ->
                 budget_config
             end

           Keyword.put(config, :budget, budget_config)
         end)
end

rag_config = Application.get_env(:agentic_assistant_platform_ve, :rag, [])
bumblebee_config = Keyword.get(rag_config, :bumblebee, [])
llm_config = Application.get_env(:agentic_assistant_platform_ve, :llm, [])
live_qa_config = Keyword.get(llm_config, :live_qa, [])

rag_config =
  case System.get_env("RAG_EMBEDDING_PROVIDER") do
    "local" -> Keyword.put(rag_config, :embedding_provider, :local)
    "bumblebee" -> Keyword.put(rag_config, :embedding_provider, :bumblebee)
    _other -> rag_config
  end

bumblebee_config =
  bumblebee_config
  |> then(fn config ->
    case System.get_env("RAG_BUMBLEBEE_ENABLED") do
      value when value in ~w(true 1 yes) -> Keyword.put(config, :enabled, true)
      value when value in ~w(false 0 no) -> Keyword.put(config, :enabled, false)
      _other -> config
    end
  end)
  |> then(fn config ->
    case System.get_env("RAG_BUMBLEBEE_MODEL_ID") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :model_id, value)
      _other -> config
    end
  end)

rag_config =
  if rag_config[:embedding_provider] == :bumblebee do
    Keyword.put(
      rag_config,
      :embedding_model,
      Keyword.get(bumblebee_config, :model_id, rag_config[:embedding_model])
    )
  else
    rag_config
  end

config :agentic_assistant_platform_ve, :rag, Keyword.put(rag_config, :bumblebee, bumblebee_config)

live_qa_config =
  live_qa_config
  |> then(fn config ->
    case System.get_env("LLM_LIVE_QA_ENABLED") do
      value when value in ~w(true 1 yes) -> Keyword.put(config, :enabled, true)
      value when value in ~w(false 0 no) -> Keyword.put(config, :enabled, false)
      _other -> config
    end
  end)
  |> then(fn config ->
    case System.get_env("LLM_LIVE_QA_DAILY_ATTEMPT_LIMIT") do
      value when is_binary(value) ->
        case Integer.parse(value) do
          {limit, ""} when limit > 0 -> Keyword.put(config, :max_daily_openrouter_attempts, limit)
          _other -> config
        end

      _other ->
        config
    end
  end)

config :agentic_assistant_platform_ve, :llm, Keyword.put(llm_config, :live_qa, live_qa_config)

openrouter_model_validation_config =
  :agentic_assistant_platform_ve
  |> Application.get_env(:openrouter_model_validation, [])
  |> then(fn config ->
    case System.get_env("OPENROUTER_VALIDATION_TENANT_PUBLIC_ID") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :tenant_public_id, value)
      _other -> config
    end
  end)
  |> then(fn config ->
    case System.get_env("OPENROUTER_VALIDATION_WORKFLOW_PROMPT") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :workflow_prompt, value)
      _other -> config
    end
  end)
  |> then(fn config ->
    case System.get_env("OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS") do
      value when is_binary(value) ->
        case Integer.parse(value) do
          {limit, ""} when limit > 0 -> Keyword.put(config, :max_live_attempts, limit)
          _other -> config
        end

      _other ->
        config
    end
  end)

config :agentic_assistant_platform_ve,
       :openrouter_model_validation,
       openrouter_model_validation_config

runtime_adoption_bool = fn value ->
  case value && String.downcase(String.trim(value)) do
    "true" -> true
    "1" -> true
    "yes" -> true
    "false" -> false
    "0" -> false
    "no" -> false
    _other -> nil
  end
end

runtime_adoption_list = fn value ->
  value
  |> to_string()
  |> String.split(",", trim: true)
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))
end

runtime_adoption_choice = fn value, allowed ->
  with value when is_binary(value) <- value,
       normalized <- value |> String.trim() |> String.downcase(),
       true <- normalized in allowed do
    normalized
  else
    _other -> nil
  end
end

runtime_adoption_string = fn value ->
  with value when is_binary(value) <- value,
       normalized <- String.trim(value),
       true <- normalized != "" do
    normalized
  else
    _other -> nil
  end
end

agentic_workflow_runtime_adoption_config =
  :agentic_assistant_platform_ve
  |> Application.get_env(:agentic_workflow_runtime_adoption, [])
  |> then(fn config ->
    case runtime_adoption_bool.(System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ENABLED")) do
      value when is_boolean(value) -> Keyword.put(config, :enabled, value)
      nil -> config
    end
  end)
  |> then(fn config ->
    case runtime_adoption_choice.(
           System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_MODE"),
           ["canary", "default"]
         ) do
      value when is_binary(value) -> Keyword.put(config, :mode, value)
      nil -> config
    end
  end)
  |> then(fn config ->
    case runtime_adoption_choice.(
           System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_STRATEGY"),
           ["allowlist", "percentage", "cohort"]
         ) do
      value when is_binary(value) -> Keyword.put(config, :strategy, value)
      nil -> config
    end
  end)
  |> then(fn config ->
    case runtime_adoption_string.(System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ENVIRONMENT")) do
      value when is_binary(value) -> Keyword.put(config, :environment, value)
      nil -> config
    end
  end)
  |> then(fn config ->
    case runtime_adoption_string.(
           System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ROLLOUT_SCOPE")
         ) do
      value when is_binary(value) -> Keyword.put(config, :rollout_scope, value)
      nil -> config
    end
  end)
  |> then(fn config ->
    case System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_TENANT_PUBLIC_IDS") do
      value when is_binary(value) and value != "" ->
        Keyword.put(config, :tenant_public_ids, runtime_adoption_list.(value))

      _other ->
        config
    end
  end)
  |> then(fn config ->
    case System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ASSISTANT_PUBLIC_IDS") do
      value when is_binary(value) and value != "" ->
        Keyword.put(config, :assistant_public_ids, runtime_adoption_list.(value))

      _other ->
        config
    end
  end)
  |> then(fn config ->
    case runtime_adoption_bool.(
           System.get_env("AGENTIC_WORKFLOW_RUNTIME_ADOPTION_MIN_LIVE_EVAL_REQUIRED")
         ) do
      value when is_boolean(value) -> Keyword.put(config, :min_live_eval_required, value)
      nil -> config
    end
  end)

config :agentic_assistant_platform_ve,
       :agentic_workflow_runtime_adoption,
       agentic_workflow_runtime_adoption_config

if sentry_dsn = System.get_env("SENTRY_DSN") do
  sentry_environment = System.get_env("SENTRY_ENVIRONMENT") || to_string(config_env())

  config :sentry,
    dsn: sentry_dsn,
    environment_name: sentry_environment,
    release:
      System.get_env("SENTRY_RELEASE") ||
        System.get_env("RELEASE_NAME") ||
        System.get_env("KAMAL_VERSION")
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  token_digest_secret =
    System.get_env("TOKEN_DIGEST_SECRET") ||
      raise """
      environment variable TOKEN_DIGEST_SECRET is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  credentials_key =
    System.get_env("AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY") ||
      raise """
      environment variable AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY is missing.
      You can generate one by calling:
      mix run -e 'IO.puts(32 |> :crypto.strong_rand_bytes() |> Base.encode64())'
      """

  host = System.get_env("PHX_HOST") || "example.com"
  scheme = System.get_env("PHX_SCHEME") || "https"

  default_url_port =
    case scheme do
      "http" -> "80"
      _scheme -> "443"
    end

  url_port = String.to_integer(System.get_env("PHX_URL_PORT") || default_url_port)

  config :agentic_assistant_platform_ve, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")
  config :agentic_assistant_platform_ve, :token_digest_secret, token_digest_secret
  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Vault, key: credentials_key

  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
    url: [host: host, port: url_port, scheme: scheme],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end

# Apply native TLS last, including after production endpoint defaults.
if System.get_env("ASSISTANT_TLS_CERT") || System.get_env("ASSISTANT_TLS_KEY") do
  case AgenticAssistantPlatformVe.AgentRuntime.Transport.endpoint_config(System.get_env()) do
    {:ok, options} ->
      config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint, options

    {:error, _reason} ->
      raise "assistant TLS requires certificate, private key, HTTPS public origin and valid PORT"
  end
else
  config :agentic_assistant_platform_ve, AgenticAssistantPlatformVeWeb.Endpoint,
    http: [port: port]
end
