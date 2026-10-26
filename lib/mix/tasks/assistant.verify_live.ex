defmodule Mix.Tasks.Assistant.VerifyLive do
  use Mix.Task

  @shortdoc "Explicit synthetic local OAuth/OpenRouter/semantic acceptance with a persistent USD cap"
  @moduledoc """
  Local opt-in only. Requires --tenant-public-id, --primary oauth, --fallback
  openrouter, --openrouter-budget-usd 1.00, --acceptance-id and --handoff pointing
  to the existing private bootstrap file. Optional --base-url (loopback HTTP,
  default http://127.0.0.1:4107) and --case matrix|semantic|refresh|oauth|summary|
  fallback|cancel|boundaries|quota. Subset success never means the matrix passed.

  The task pauses the local inference queue before startup and explicitly runs
  its own accepted durable turns. It makes genuine provider calls. Every paid
  wire commits USD0.10 against the same immutable acceptance ledger, with no
  refunds or reset. An unknown charge stops further paid calls. Start configured
  pinned Bumblebee serving explicitly before semantic acceptance; no implicit
  download or deterministic-hash substitution is performed here. Routine tests
  never invoke this task. There is no OpenAI API-key live mode.
  """

  @impl true
  def run(args) do
    {opts, rest, invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          primary: :string,
          fallback: :string,
          openrouter_budget_usd: :string,
          acceptance_id: :string,
          handoff: :string,
          base_url: :string,
          case: :string
        ]
      )

    opts = Keyword.put_new(opts, :base_url, "http://127.0.0.1:4107")
    uri = URI.parse(opts[:base_url])

    if Mix.env() != :dev or rest != [] or invalid != [] or
         Enum.any?(
           [:tenant_public_id, :acceptance_id, :handoff, :openrouter_budget_usd],
           &(not is_binary(opts[&1]))
         ) or
         opts[:primary] != "oauth" or opts[:fallback] != "openrouter" or
         (opts[:case] || "matrix") not in ~w(matrix semantic refresh oauth summary fallback cancel boundaries quota) or
         uri.scheme != "http" or uri.host not in ["127.0.0.1", "localhost"] or
         uri.userinfo != nil or uri.query != nil or uri.fragment != nil or
         uri.path not in [nil, ""] do
      Mix.raise("Invalid local acceptance options; see mix help assistant.verify_live")
    end

    Mix.Task.run("app.config")
    configure_local(uri.port)
    Mix.Task.run("app.start")

    unless match?(%{paused: true}, Oban.check_queue(queue: :chat)) and
             Logger.level() == :warning and
             Application.fetch_env!(
               :agentic_assistant_platform_ve,
               AgenticAssistantPlatformVe.Repo
             )[:log] == false do
      Mix.shell().error(
        Jason.encode!(%{
          qa_runtime_controls: %{
            chat_queue_paused: match?(%{paused: true}, Oban.check_queue(queue: :chat)),
            logger_level: Logger.level(),
            database_logging_disabled:
              Application.fetch_env!(
                :agentic_assistant_platform_ve,
                AgenticAssistantPlatformVe.Repo
              )[:log] == false
          }
        })
      )

      Mix.raise("Live acceptance runtime controls unavailable")
    end

    alias AgenticAssistantPlatformVe.Assistant.LiveHarness
    alias AgenticAssistantPlatformVe.Providers.Connect

    with {:ok, raw} <- Connect.read_private_source(opts[:handoff]),
         {:ok, handoff} when is_map(handoff) <- Jason.decode(raw),
         {:ok, result} <- LiveHarness.run(opts, handoff) do
      Mix.shell().info(Jason.encode!(result))
    else
      {:error, reason} when is_atom(reason) ->
        Mix.raise("Live acceptance unfinished: #{reason}")

      {:error, {name, reason, completed}} when is_atom(reason) ->
        Mix.shell().info(
          Jason.encode!(%{completed_cases: completed, unfinished_case: name, reason: reason})
        )

        Mix.raise("Live acceptance unfinished")

      _ ->
        Mix.raise("Live acceptance prerequisites unavailable")
    end
  end

  defp configure_local(port) do
    app = :agentic_assistant_platform_ve
    endpoint = AgenticAssistantPlatformVeWeb.Endpoint
    # mix app.start restarts Logger; preserve the level through that native restart.
    Application.put_env(:logger, :level, :warning)
    Logger.configure(level: :warning)
    repo = AgenticAssistantPlatformVe.Repo
    Application.put_env(app, repo, Keyword.put(Application.fetch_env!(app, repo), :log, false))
    config = Application.fetch_env!(app, endpoint)

    Application.put_env(
      app,
      endpoint,
      Keyword.merge(config, server: true, http: [ip: {127, 0, 0, 1}, port: port])
    )

    oban = Application.fetch_env!(app, Oban)
    queues = Keyword.update!(oban[:queues], :chat, &Keyword.put(&1, :paused, true))
    Application.put_env(app, Oban, Keyword.put(oban, :queues, queues))
  end
end
