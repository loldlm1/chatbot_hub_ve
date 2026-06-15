defmodule AgenticAssistantPlatformVe.RAG.Workers.PruneTracesWorker do
  use Oban.Worker, queue: :usage, max_attempts: 3

  alias AgenticAssistantPlatformVe.RAG.Traces

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    cutoff = cutoff(args)

    opts =
      []
      |> maybe_put(:tenant_id, args["tenant_id"])
      |> Keyword.put(:dry_run, Map.get(args, "dry_run", false))

    {:ok, _count} = Traces.prune_before(cutoff, opts)
    :ok
  end

  def enqueue(args \\ %{}) do
    args
    |> new()
    |> Oban.insert()
  end

  defp cutoff(%{"retention_days" => days}) when is_integer(days) and days > 0 do
    DateTime.add(DateTime.utc_now(:second), -days, :day)
  end

  defp cutoff(_args) do
    days =
      :agentic_assistant_platform_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:retrieval_trace_retention_days, 30)

    DateTime.add(DateTime.utc_now(:second), -days, :day)
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value) when is_integer(value), do: Keyword.put(opts, key, value)
  defp maybe_put(opts, _key, _value), do: opts
end
