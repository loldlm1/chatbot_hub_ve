defmodule AgenticAssistantPlatformVe.Usage.NativeEconomics do
  @moduledoc "Observed native sends and explicit hypothetical prices; never billing or allowance authority."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Usage.Pricing}
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  @tiers %{"Starter" => 150_000_000, "Growth" => 300_000_000, "Pro" => 500_000_000}

  def load(owner, opts) do
    pricing =
      Map.new(Keyword.get(opts, :pricing, Pricing.default_pricing()), fn {k, v} ->
        {to_string(k), v}
      end)

    to = Keyword.get(opts, :date_to, Date.utc_today())
    from = Keyword.get(opts, :date_from, Date.add(to, -30))

    unless match?(%Date{}, from) and match?(%Date{}, to) and Date.diff(to, from) in 0..30,
      do: raise(ArgumentError, "economics window must be at most 31 days")

    start_at = DateTime.new!(from, ~T[00:00:00], "Etc/UTC")
    end_at = DateTime.new!(Date.add(to, 1), ~T[00:00:00], "Etc/UTC")

    query =
      from(d in subquery(Dispatches.owned_query(owner)),
        join: t in Turn,
        on:
          t.id == d.chat_turn_id and
            fragment("? IS NOT DISTINCT FROM ?", t.tenant_id, d.tenant_id) and
            fragment("? IS NOT DISTINCT FROM ?", t.organization_id, d.organization_id),
        where: d.sent_at >= ^start_at and d.sent_at < ^end_at,
        select: %{
          dispatch: d,
          user_message_id: t.user_message_id,
          turn_id: t.id,
          turn_status: t.status
        }
      )

    query =
      Enum.reduce([:provider, :model], query, fn field, query ->
        case opts[field] do
          value when is_binary(value) and value != "" ->
            where(query, [d], field(d, ^field) == ^value)

          _ ->
            query
        end
      end)

    rows = Repo.all(query, log: false)
    ids = Enum.map(rows, & &1.turn_id) |> Enum.uniq()

    totals =
      from(d in subquery(Dispatches.owned_query(owner)),
        where: d.chat_turn_id in ^ids,
        group_by: d.chat_turn_id,
        select: {d.chat_turn_id, count(d.id)}
      )
      |> Repo.all(log: false)
      |> Map.new()

    turns =
      rows
      |> Enum.group_by(& &1.user_message_id)
      |> Enum.map(fn {_, rows} ->
        whole? = length(rows) == totals[hd(rows).turn_id]
        sends = Enum.map(rows, & &1.dispatch)
        input = if whole?, do: known_sum(Enum.map(sends, & &1.input_tokens))
        output = if whole?, do: known_sum(Enum.map(sends, & &1.output_tokens))
        cost = if whole?, do: known_sum(Enum.map(sends, & &1.provider_actual_cost_micros))

        %{
          completed?: hd(rows).turn_status == "completed",
          input_tokens: input,
          output_tokens: output,
          provider_requests: length(sends),
          provider_actual_cost_micros: cost,
          estimated_cost_micros: estimate(input, output, pricing)
        }
      end)

    completed = Enum.filter(turns, & &1.completed?)
    estimate = known_mean(Enum.map(turns, & &1.estimated_cost_micros))
    actual = known_mean(Enum.map(turns, & &1.provider_actual_cost_micros))
    margin = margin(opts)

    %{
      pricing: pricing,
      margin_target: margin,
      cohort: "actual_dispatches_in_window",
      window: %{from: from, to: to},
      completed_message_count: length(completed),
      incurred_message_count: length(turns),
      provider_request_count: length(rows),
      failed_provider_request_count:
        Enum.count(rows, &(&1.dispatch.outcome not in [nil, "completed"])),
      averages: averages(completed),
      billable_averages: averages(turns),
      estimated_cost_per_message_micros: estimate,
      provider_actual_cost_per_message_micros: actual,
      historical_cost_per_message_micros: actual,
      estimated_cost_samples: samples(estimate),
      provider_actual_cost_samples: samples(actual),
      coverage: %{
        turn_count: length(turns),
        complete_usage_turns:
          Enum.count(turns, &(is_integer(&1.input_tokens) and is_integer(&1.output_tokens))),
        settled_cost_turns: Enum.count(turns, &is_integer(&1.provider_actual_cost_micros)),
        reported_input_dispatches: Enum.count(rows, &is_integer(&1.dispatch.input_tokens)),
        reported_output_dispatches: Enum.count(rows, &is_integer(&1.dispatch.output_tokens)),
        settled_cost_dispatches:
          Enum.count(rows, &is_integer(&1.dispatch.provider_actual_cost_micros))
      },
      tiers:
        Map.new(@tiers, fn {tier, revenue} ->
          count =
            if is_integer(estimate) and estimate > 0,
              do: div(trunc(revenue * (1.0 - margin)), estimate)

          {tier,
           %{
             monthly_price_micros: revenue,
             customer_label: "illustrative",
             suggested_visible_message_allowance: count,
             internal_fair_use_required?: true
           }}
        end)
    }
  end

  defp known_sum([]), do: nil
  defp known_sum(values), do: if(Enum.all?(values, &is_integer/1), do: Enum.sum(values))

  defp known_mean(values) do
    case known_sum(values) do
      nil -> nil
      sum -> div(sum, length(values))
    end
  end

  defp observed_mean(values), do: values |> Enum.filter(&is_integer/1) |> known_mean()

  defp estimate(input, output, %{
         "input_micros_per_million" => a,
         "output_micros_per_million" => b
       })
       when is_integer(input) and is_integer(output) and is_integer(a) and a >= 0 and
              is_integer(b) and b >= 0,
       do: div(input * a + output * b + 999_999, 1_000_000)

  defp estimate(_, _, _), do: nil

  defp samples(cost),
    do:
      Map.new([100, 1_000, 10_000], &{Integer.to_string(&1), if(is_integer(cost), do: &1 * cost)})

  defp request_mean([]), do: nil
  defp request_mean(turns), do: Enum.sum(Enum.map(turns, & &1.provider_requests)) / length(turns)

  defp averages(turns) do
    inputs = Enum.map(turns, & &1.input_tokens)
    outputs = Enum.map(turns, & &1.output_tokens)

    %{
      mean_input_tokens: observed_mean(inputs),
      mean_output_tokens: observed_mean(outputs),
      mean_provider_requests: request_mean(turns),
      p50_input_tokens: percentile(inputs, 0.5),
      p90_input_tokens: percentile(inputs, 0.9),
      p95_input_tokens: percentile(inputs, 0.95),
      p50_output_tokens: percentile(outputs, 0.5),
      p90_output_tokens: percentile(outputs, 0.9),
      p95_output_tokens: percentile(outputs, 0.95)
    }
  end

  defp percentile(values, p) do
    values = Enum.filter(values, &is_integer/1) |> Enum.sort()
    if values != [], do: Enum.at(values, max(ceil(length(values) * p) - 1, 0))
  end

  defp margin(opts) do
    case opts[:margin_target] do
      value when is_float(value) and value >= 0 and value < 1 -> value
      value when is_integer(value) and value >= 0 and value < 100 -> value / 100
      _ -> 0.7
    end
  end
end
