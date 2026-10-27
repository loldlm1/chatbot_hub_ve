defmodule AgenticAssistantPlatformVe.MixProject do
  use Mix.Project

  def project do
    [
      app: :agentic_assistant_platform_ve,
      version: "0.1.0",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit],
        ignore_warnings: ".dialyzer_ignore.exs",
        list_unused_filters: true
      ],
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {AgenticAssistantPlatformVe.Application, []},
      extra_applications: [:logger, :runtime_tools, :crypto]
    ]
  end

  def cli do
    [
      preferred_envs: [
        precommit: :test,
        "quality.baseline": :test,
        "quality.agent": :test,
        "quality.full": :test,
        "quality.report": :test,
        "quality.credo": :test,
        "quality.security": :test,
        "quality.deps": :test,
        "quality.dialyzer": :test,
        "quality.docs": :test
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.5"},
      {:phoenix_html, "~> 4.3.0"},
      {:phoenix_template, "~> 1.1"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, "~> 0.22"},
      {:req, "~> 0.7.2"},
      {:finch, path: "vendor/finch", override: true},
      {:beam_weaver, path: "vendor/beam_weaver", override: true},
      # Keep the accepted runtime catalog pinned when resolving presentation dependencies.
      {:llm_db, "== 2026.10.6", override: true},
      {:req_llm, path: "vendor/req_llm", override: true},
      {:oban, "~> 2.22"},
      {:pgvector, "~> 0.3.1"},
      {:nx, "~> 0.10.0"},
      {:exla, "~> 0.10.0"},
      {:bumblebee, "~> 0.6.3"},
      {:bcrypt_elixir, "~> 3.3"},
      {:nimble_options, "~> 1.1"},
      {:hammer, "~> 7.3"},
      {:cloak_ecto, "~> 1.3"},
      {:sentry, "~> 13.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:jsv, "~> 0.20"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, path: "vendor/bandit", override: true},
      {:thousand_island, path: "vendor/thousand_island", override: true},
      {:decimal, "~> 3.0", override: true},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14.1", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:doctor, "~> 0.23.0", only: [:dev, :test], runtime: false},
      {:mox, "~> 1.2", only: :test},
      # Bypass uses Cowboy in tests; retain the structured-header validation fix.
      {:cowlib,
       github: "ninenines/cowlib",
       ref: "4401b858f2229abb3ea115c60924f6c77e5f8aa3",
       only: :test,
       override: true},
      {:bypass, "~> 2.1", only: :test}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "quality.size": ["quality.module_size --mode fail --warn 1300 --fail 2100"],
      "quality.credo": ["credo --strict --only warning"],
      "quality.security": ["sobelow --skip --exit low"],
      "quality.deps": ["deps.audit --ignore-file .mix_audit.ignore"],
      "quality.dialyzer": ["dialyzer"],
      "quality.docs": ["doctor --raise"],
      "quality.report": ["quality.baseline --mode report --suite fast"],
      "quality.full": ["quality.baseline --mode report --suite full"],
      "quality.agent": ["quality.baseline --mode fail --suite full"],
      precommit: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "xref graph --format stats --label compile-connected",
        "quality.size",
        "test"
      ]
    ]
  end
end
