defmodule AgenticAssistantPlatformVe.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    :ok = AgenticAssistantPlatformVe.Providers.LogFilter.install()

    children =
      [
        AgenticAssistantPlatformVeWeb.Telemetry,
        AgenticAssistantPlatformVe.Vault,
        AgenticAssistantPlatformVe.Repo,
        {Oban, Application.fetch_env!(:agentic_assistant_platform_ve, Oban)},
        {AgenticAssistantPlatformVe.RateLimit,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rate_limit)},
        {Task.Supervisor,
         name: AgenticAssistantPlatformVe.Assistant.CleanupSupervisor, max_children: 50},
        {Registry, keys: :unique, name: AgenticAssistantPlatformVe.Chat.ActiveTurns},
        Supervisor.child_spec(
          {Task.Supervisor,
           name: AgenticAssistantPlatformVe.Chat.StreamSupervisor, max_children: 100},
          id: AgenticAssistantPlatformVe.Chat.StreamSupervisor
        ),
        AgenticAssistantPlatformVe.Providers.Admission,
        Supervisor.child_spec(
          {AgenticAssistantPlatformVe.Providers.Admission,
           name: AgenticAssistantPlatformVe.Chat.StreamAdmission,
           global_limit: 100,
           per_tenant_limit: 10},
          id: AgenticAssistantPlatformVe.Chat.StreamAdmission
        ),
        AgenticAssistantPlatformVe.Providers.Cooldown,
        {AgenticAssistantPlatformVe.RAG.Cache,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rag)[:retrieval_cache] || []}
      ]
      |> Kernel.++(AgenticAssistantPlatformVe.RAG.Embeddings.Serving.children())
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
