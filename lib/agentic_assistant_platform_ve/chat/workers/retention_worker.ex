defmodule AgenticAssistantPlatformVe.Chat.Workers.RetentionWorker do
  use Oban.Worker, queue: :usage, max_attempts: 3

  alias AgenticAssistantPlatformVe.Chat.Retention

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => id}})
      when not is_integer(id) or id <= 0, do: {:cancel, "invalid_scope"}

  def perform(%Oban.Job{args: args}) do
    opts =
      []
      |> maybe_put(:tenant_id, args["tenant_id"])
      |> maybe_put(:limit, args["limit"])
      |> Keyword.put(:dry_run, Map.get(args, "dry_run", false))

    {:ok, result} = Retention.run(opts)

    if not opts[:dry_run] and Enum.any?(result, fn {_key, count} -> count > 0 end) do
      args = Map.new(opts, fn {key, value} -> {Atom.to_string(key), value} end)

      case args
           |> new(
             schedule_in: 1,
             unique: [
               period: 60,
               keys: [:tenant_id],
               states: [:available, :scheduled, :retryable]
             ]
           )
           |> Oban.insert() do
        {:ok, _} -> :ok
        {:error, _} -> {:error, :enqueue_failed}
      end
    else
      :ok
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
