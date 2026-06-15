defmodule AgenticAssistantPlatformVe.Usage.Workers.PruneWorker do
  use Oban.Worker, queue: :usage, max_attempts: 3

  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits
  alias AgenticAssistantPlatformVe.Usage

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    cutoff = cutoff(args)

    opts =
      []
      |> maybe_put(:tenant_id, args["tenant_id"])
      |> Keyword.put(:dry_run, Map.get(args, "dry_run", false))

    {:ok, _count} = Usage.prune_events_before(cutoff, opts)
    {:ok, _count} = AttemptIOAudits.prune_expired(opts)
    {:ok, _count} = StructuredOutputAudits.prune_expired(opts)
    {:ok, _count} = ToolLoopAudits.prune_expired(opts)
    :ok
  end

  def enqueue(args \\ %{}) do
    args
    |> new()
    |> Oban.insert()
  end

  defp cutoff(%{"cutoff" => value}) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      {:error, _reason} -> default_cutoff()
    end
  end

  defp cutoff(%{"retention_days" => days}) when is_integer(days) and days > 0 do
    DateTime.add(DateTime.utc_now(:second), -days, :day)
  end

  defp cutoff(_args), do: default_cutoff()

  defp default_cutoff do
    days =
      :agentic_assistant_platform_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:usage_event_retention_days, 90)

    DateTime.add(DateTime.utc_now(:second), -days, :day)
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value) when is_integer(value), do: Keyword.put(opts, key, value)
  defp maybe_put(opts, _key, _value), do: opts
end
