defmodule ChatbotHubVe.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        ChatbotHubVeWeb.Telemetry,
        ChatbotHubVe.Vault,
        ChatbotHubVe.Repo,
        {Oban, Application.fetch_env!(:agentic_assistant_platform_ve, Oban)},
        {ChatbotHubVe.RateLimit,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rate_limit)},
        ChatbotHubVe.LLM.ConcurrencyLimiter,
        ChatbotHubVe.LLM.ProviderPacer,
        {ChatbotHubVe.RAG.Cache,
         Application.fetch_env!(:agentic_assistant_platform_ve, :rag)[:retrieval_cache] || []}
      ]
      |> Kernel.++(ChatbotHubVe.RAG.Embeddings.Serving.children())
      |> Kernel.++([
        {DNSCluster,
         query: Application.get_env(:agentic_assistant_platform_ve, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: ChatbotHubVe.PubSub},
        # Start a worker by calling: ChatbotHubVe.Worker.start_link(arg)
        # {ChatbotHubVe.Worker, arg},
        # Start to serve requests, typically the last entry
        ChatbotHubVeWeb.Endpoint
      ])

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ChatbotHubVe.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ChatbotHubVeWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
