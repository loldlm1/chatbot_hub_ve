defmodule AgenticAssistantPlatformVe.Usage.Workers.DailyRollupWorker do
  use Oban.Worker, queue: :usage, max_attempts: 3

  alias AgenticAssistantPlatformVe.Usage

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    date = parse_date(args["date"]) || Date.add(Date.utc_today(), -1)

    opts =
      case args["tenant_id"] do
        tenant_id when is_integer(tenant_id) -> [tenant_id: tenant_id]
        _other -> []
      end

    case Usage.rollup_date(date, opts) do
      {:ok, _count} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def enqueue(args \\ %{}) do
    args
    |> new()
    |> Oban.insert()
  end

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  defp parse_date(%Date{} = date), do: date
  defp parse_date(_value), do: nil
end
