defmodule AgenticAssistantPlatformVe.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # ReqLLM's non-debug error logs include raw provider bodies and headers.
    # Suppress its modules, including async transport tasks, before any dispatch.
    Logger.put_application_level(:req_llm, :none)
    AgenticAssistantPlatformVeWeb.Plugs.WidgetClientIP.validate_config!()

    children =
      [
        AgenticAssistantPlatformVeWeb.Telemetry,
        AgenticAssistantPlatformVe.Vault,
        AgenticAssistantPlatformVe.Repo,
        {Oban, Application.fetch_env!(:agentic_assistant_platform_ve, Oban)},
        AgenticAssistantPlatformVe.AgentRuntime.RecoveryScheduler,
        {AgenticAssistantPlatformVe.RateLimit,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rate_limit)},
        AgenticAssistantPlatformVe.LLM.ConcurrencyLimiter,
        AgenticAssistantPlatformVe.LLM.ProviderPacer,
        {AgenticAssistantPlatformVe.RAG.Cache,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rag)[:retrieval_cache] || []}
      ]
      |> Kernel.++(AgenticAssistantPlatformVe.RAG.Embeddings.Serving.children())
      |> Kernel.++(AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthLoopback.children())
      |> Kernel.++([
        {DNSCluster,
         query: Application.get_env(:agentic_assistant_platform_ve, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: AgenticAssistantPlatformVe.PubSub},
        # Start a worker by calling: AgenticAssistantPlatformVe.Worker.start_link(arg)
        # {AgenticAssistantPlatformVe.Worker, arg},
        # Start to serve requests, typically the last entry
        AgenticAssistantPlatformVeWeb.Endpoint
      ])

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: AgenticAssistantPlatformVe.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    AgenticAssistantPlatformVeWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
