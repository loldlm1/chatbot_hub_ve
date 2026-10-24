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

  @doc "Stores only provider-reported numeric usage, never payloads or private reasoning."
  def observe_usage(%Permit{} = permit, usage) when is_map(usage) do
    Admission.transaction(fn _ ->
      dispatch = Router.owned!(permit)

      unless dispatch.status in ["in_flight", "unknown", "finished"],
        do: Repo.rollback(:dispatch_not_sent)

      attrs =
        for {field, aliases} <- [
              input_tokens: [:input_tokens, "input_tokens", :prompt_tokens, "prompt_tokens"],
              output_tokens: [
                :output_tokens,
                "output_tokens",
                :completion_tokens,
                "completion_tokens"
              ]
            ],
            value =
              Enum.find_value(aliases, fn key ->
                case Map.get(usage, key) do
                  n when is_integer(n) and n >= 0 and n <= 2_147_483_647 -> {:present, n}
                  _ -> nil
                end
              end),
            do: {field, elem(value, 1)}

      dispatch =
        if attrs == [],
          do: dispatch,
          else: update!(dispatch, Keyword.put(attrs, :usage_source, "provider_reported"))

      record_usage!(dispatch)
      dispatch
    end)
  end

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
      record_usage!(dispatch)
      dispatch
    end)
  end

  def close(%Permit{} = permit, outcome) when outcome in @outcomes do
    Admission.transaction(fn now ->
      dispatch = Router.owned!(permit)
      if dispatch.status == "prepared", do: Repo.rollback(:dispatch_not_sent)

      if dispatch.status in ["in_flight", "unknown"] do
        status =
          if dispatch.provider == "openai" or settled?(dispatch.id),
            do: "finished",
            else: "unknown"

        outcome = if dispatch.outcome == "ineligible", do: "ineligible", else: to_string(outcome)

        dispatch =
          update!(dispatch,
            status: status,
            outcome: outcome,
            finished_at: now,
            latency_ms:
              if(dispatch.sent_at, do: max(DateTime.diff(now, dispatch.sent_at, :millisecond), 0))
          )

        ReconciliationWorker.enqueue!(dispatch)
        record_usage!(dispatch)
        dispatch
      else
        record_usage!(dispatch)
        dispatch
      end
    end)
  end

  @doc false
  def record_usage!(dispatch),
    do:
      AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker.enqueue!(
        dispatch
      )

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
  def reap_if_needed do
    stale =
      from(d in Dispatch,
        join: r in Run,
        on: r.id == d.run_id,
        where:
          d.status in ["prepared", "in_flight"] and
            (d.permit_until <= fragment("clock_timestamp()") or r.status != "running" or
               r.fence != d.fence)
      )

    if Repo.exists?(stale, log: false), do: Admission.transaction(&reap!/1)
    :ok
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

        updated = update!(dispatch, status: "unknown", outcome: outcome)
        ReconciliationWorker.enqueue!(updated)
        record_usage!(updated)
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
