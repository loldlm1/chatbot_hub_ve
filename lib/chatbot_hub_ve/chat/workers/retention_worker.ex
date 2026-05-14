defmodule ChatbotHubVe.Chat.Workers.RetentionWorker do
  use Oban.Worker, queue: :usage, max_attempts: 3

  alias ChatbotHubVe.Chat.Retention

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    opts =
      []
      |> maybe_put(:tenant_id, args["tenant_id"])
      |> maybe_put(:limit, args["limit"])
      |> Keyword.put(:dry_run, Map.get(args, "dry_run", false))

    case Retention.run(opts) do
      {:ok, _result} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def enqueue(args \\ %{}) do
    args
    |> new()
    |> Oban.insert()
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value) when is_integer(value), do: Keyword.put(opts, key, value)
  defp maybe_put(opts, _key, _value), do: opts
end
