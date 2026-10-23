defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Settlement do
  @moduledoc "Actual provider charges settle original reservations; absence retains a hold."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Dispatch,
    Pricing,
    Router,
    ReconciliationWorker
  }

  alias Dispatch.Permit

  @outcomes ~w(completed quota unavailable timeout authentication permission ineligible cancelled incomplete)a

  def observe(%Permit{} = permit, generation_id, cost) do
    Admission.transaction(fn _ ->
      dispatch = Router.owned!(permit)

      unless dispatch.status in ["in_flight", "unknown", "finished"],
        do: Repo.rollback(:dispatch_not_sent)

      dispatch = generation!(dispatch, generation_id, cost)

      if dispatch.provider == "openrouter" and not is_nil(cost) do
        case Pricing.cost_micros(cost) do
          {:ok, actual} ->
            case Allowances.settle!(dispatch.id, actual) do
              :conflict -> update!(dispatch, status: "unknown", outcome: "ineligible")
              :qualification_breach -> update!(dispatch, outcome: "ineligible")
              :ok -> :ok
            end

          {:error, _} ->
            :ok
        end
      end

      dispatch = Repo.get!(Dispatch, dispatch.id, log: false)

      dispatch =
        if dispatch.status == "unknown" and settled?(dispatch.id),
          do: update!(dispatch, status: "finished"),
          else: dispatch

      ReconciliationWorker.enqueue!(dispatch)
      dispatch
    end)
  end

  def close(%Permit{} = permit, outcome) when outcome in @outcomes do
    Admission.transaction(fn _ ->
      dispatch = Router.owned!(permit)
      if dispatch.status == "prepared", do: Repo.rollback(:dispatch_not_sent)

      if dispatch.status in ["in_flight", "unknown"] do
        status =
          if dispatch.provider == "openai" or settled?(dispatch.id),
            do: "finished",
            else: "unknown"

        outcome = if dispatch.outcome == "ineligible", do: "ineligible", else: to_string(outcome)
        dispatch = update!(dispatch, status: status, outcome: outcome)
        ReconciliationWorker.enqueue!(dispatch)
        dispatch
      else
        dispatch
      end
    end)
  end

  def release_unsent(%Permit{} = permit) do
    Admission.transaction(fn _ ->
      dispatch = Router.owned!(permit)

      unless dispatch.status in ["prepared", "released"],
        do: Repo.rollback(:dispatch_may_have_been_sent)

      Allowances.release_unsent!(dispatch.id)
      update!(dispatch, status: "released")
    end)
  end

  @doc false
  def reap!(now) do
    stale =
      Repo.all(
        from(d in Dispatch,
          join: r in Run,
          on: r.id == d.run_id,
          where:
            d.status in ["prepared", "in_flight"] and
              (d.permit_until <= ^now or r.status != "running" or r.fence != d.fence),
          order_by: [asc: d.inserted_at],
          limit: 100
        ),
        log: false
      )

    Enum.each(stale, fn dispatch ->
      if dispatch.status == "prepared" do
        Allowances.release_unsent!(dispatch.id)
        update!(dispatch, status: "released")
      else
        outcome = if dispatch.outcome == "ineligible", do: "ineligible", else: "timeout"

        dispatch
        |> update!(status: "unknown", outcome: outcome)
        |> ReconciliationWorker.enqueue!()
      end
    end)

    length(stale)
  end

  defp generation!(dispatch, nil, _), do: dispatch

  defp generation!(dispatch, id, cost) when is_binary(id) and byte_size(id) in 1..256 do
    cond do
      not String.valid?(id) or not Regex.match?(~r/\A[a-zA-Z0-9._:-]+\z/, id) ->
        invalid_generation!(dispatch, cost)

      dispatch.generation_id in [nil, id] ->
        if dispatch.generation_id, do: dispatch, else: update!(dispatch, generation_id: id)

      dispatch.provider == "openrouter" ->
        invalid_generation!(dispatch, cost)

      true ->
        Repo.rollback(:generation_conflict)
    end
  end

  defp generation!(dispatch, _, cost), do: invalid_generation!(dispatch, cost)

  defp invalid_generation!(%Dispatch{provider: "openrouter"} = dispatch, cost) do
    actual =
      case Pricing.cost_micros(cost) do
        {:ok, value} -> value
        _ -> nil
      end

    Allowances.quarantine_generation!(dispatch.id, actual)
    update!(dispatch, status: "unknown", outcome: "ineligible")
  end

  defp invalid_generation!(_, _), do: Repo.rollback(:invalid_generation)

  defp settled?(id) do
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Reservation

    Repo.exists?(from(r in Reservation, where: r.dispatch_id == ^id and r.status == "settled"),
      log: false
    )
  end

  defp update!(row, attrs), do: row |> Ecto.Changeset.change(attrs) |> Repo.update!(log: false)
end
