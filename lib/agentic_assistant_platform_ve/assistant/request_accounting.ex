defmodule AgenticAssistantPlatformVe.Assistant.RequestAccounting do
  @moduledoc "Request-bound durable callbacks. Receipt collection never calls the execution guard."
  alias AgenticAssistantPlatformVe.Assistant.{Audit, LiveBudget}

  def reserve(_scope, nil, _model, _purpose), do: {:ok, nil}

  def reserve(scope, run_id, model, purpose) do
    case Audit.reserve_request(scope, run_id, model, purpose) do
      {:ok, request} -> {:ok, request.id}
      _ -> {:error, :accounting_unavailable}
    end
  end

  def dispatched(scope, id, budget \\ nil)

  def dispatched(scope, id, budget) when not is_nil(budget),
    do: LiveBudget.dispatch(scope, budget, id)

  def dispatched(_scope, nil, nil), do: :ok
  def dispatched(scope, id, nil), do: Audit.mark_dispatched(scope, id) |> result()

  def callbacks(scope, id, notify, budget \\ nil)
  def callbacks(_scope, nil, _notify, nil), do: []

  def callbacks(scope, id, notify, budget) do
    [
      on_reported_model: fn name ->
        answer = Audit.receipt(scope, id, %{actual_model: name}) |> result()
        if answer != :ok, do: notify.()
        answer
      end,
      on_reported_usage: fn receipt ->
        answer =
          with :ok <- Audit.receipt(scope, id, receipt) |> result(),
               do: reconcile(scope, id, budget)

        if answer != :ok, do: notify.()
        answer
      end,
      on_request_outcome: fn status, reason ->
        answer =
          with :ok <- finish(scope, id, status, reason),
               do: reconcile(scope, id, budget)

        if answer != :ok, do: notify.()
        answer
      end
    ]
  end

  defp reconcile(_, _, nil), do: :ok
  defp reconcile(scope, id, budget), do: LiveBudget.reconcile(scope, budget, id)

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
