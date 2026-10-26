defmodule AgenticAssistantPlatformVe.Assistant.RequestAccounting do
  @moduledoc "Request-bound durable callbacks. Receipt collection never calls the execution guard."
  alias AgenticAssistantPlatformVe.Assistant.Audit

  def reserve(_scope, nil, _model, _purpose), do: {:ok, nil}

  def reserve(scope, run_id, model, purpose) do
    case Audit.reserve_request(scope, run_id, model, purpose) do
      {:ok, request} -> {:ok, request.id}
      _ -> {:error, :accounting_unavailable}
    end
  end

  def dispatched(_scope, nil), do: :ok
  def dispatched(scope, id), do: Audit.mark_dispatched(scope, id) |> result()

  def callbacks(_scope, nil, _notify), do: []

  def callbacks(scope, id, notify) do
    [
      on_reported_usage: fn receipt ->
        answer = Audit.receipt(scope, id, receipt) |> result()
        if answer != :ok, do: notify.()
        answer
      end,
      on_request_outcome: fn status, reason ->
        answer = finish(scope, id, status, reason)
        if answer != :ok, do: notify.()
        answer
      end
    ]
  end

  def finish(scope, id, status, reason \\ nil)
  def finish(_scope, nil, _, _), do: :ok

  def finish(scope, id, status, reason) do
    case Audit.finish_request(scope, id, status, reason) do
      {:error, :already_terminal} when status != :completed -> :ok
      other -> result(other)
    end
  end

  def cleanup(scope, requests) do
    if requests != [] do
      Task.Supervisor.start_child(AgenticAssistantPlatformVe.Assistant.CleanupSupervisor, fn ->
        Enum.each(requests, fn {id, status} -> finish(scope, id, status) end)
      end)
    end

    :ok
  end

  defp result({:ok, _}), do: :ok
  defp result(_), do: {:error, :accounting_unavailable}
end
