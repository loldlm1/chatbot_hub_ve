defmodule AgenticAssistantPlatformVe.AdminOperations.AttemptComparison do
  @moduledoc """
  Bounded comparison rows for tenant-scoped LLM attempts.

  Only approved route, model, outcome, timing, usage, cost, and diagnosis fields
  are projected. Raw metadata maps are never accepted by the presentation layer.
  """

  @maximum_selection 3
  @maximum_param_bytes 128

  @spec from_turn(map(), term()) :: map()
  def from_turn(workspace, selected_param) do
    rows =
      workspace.timeline
      |> Enum.filter(&is_integer(&1.attempt_id))
      |> Enum.uniq_by(& &1.attempt_id)
      |> Enum.map(&timeline_row/1)

    build(rows, selected_param, [])
  end

  @spec from_attempt(map(), term()) :: map()
  def from_attempt(audit, selected_param) do
    current = current_attempt_row(audit)

    rows =
      [current | Enum.map(audit.sibling_attempts, &sibling_row/1)]
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{&1.attempt_number || 0, &1.id})

    build(rows, selected_param, [current.id])
  end

  @spec toggle(map(), term()) :: {:ok, [integer()]} | {:error, :selection_limit}
  def toggle(%{selected_ids: selected_ids, available_ids: available_ids}, attempt_id) do
    with {:ok, attempt_id} <- positive_integer(attempt_id),
         true <- attempt_id in available_ids do
      cond do
        attempt_id in selected_ids ->
          {:ok, List.delete(selected_ids, attempt_id)}

        length(selected_ids) < @maximum_selection ->
          {:ok, selected_ids ++ [attempt_id]}

        true ->
          {:error, :selection_limit}
      end
    else
      _other -> {:ok, selected_ids}
    end
  end

  @spec encode([integer()]) :: String.t() | nil
  def encode([]), do: nil
  def encode(ids), do: Enum.join(ids, ",")

  def maximum_selection, do: @maximum_selection

  defp build(rows, selected_param, defaults) do
    available_ids = Enum.map(rows, & &1.id)
    selected_ids = parse(selected_param, available_ids, defaults)

    %{
      available: rows,
      available_ids: available_ids,
      selected_ids: selected_ids,
      selected: Enum.filter(rows, &(&1.id in selected_ids)),
      maximum_selection: @maximum_selection
    }
  end

  defp parse(value, available_ids, defaults)
       when is_binary(value) and byte_size(value) <= @maximum_param_bytes do
    selected =
      value
      |> String.split(",", trim: true)
      |> Enum.reduce([], fn part, acc ->
        case positive_integer(part) do
          {:ok, id} ->
            if id in available_ids and id not in acc, do: acc ++ [id], else: acc

          _other ->
            acc
        end
      end)
      |> Enum.take(@maximum_selection)

    if selected == [], do: defaults, else: selected
  end

  defp parse(_value, _available_ids, defaults), do: defaults

  defp timeline_row(event) do
    %{
      id: event.attempt_id,
      attempt_number: nil,
      phase: event.phase,
      route: event.route_id,
      provider: event.provider,
      model: event.model,
      outcome: event.status,
      wall_time_ms: event.wall_elapsed_ms || event.latency_ms,
      provider_time_ms: event.provider_elapsed_ms,
      total_tokens: event.tokens || 0,
      estimated_cost_micros: event.estimated_cost_micros || 0,
      provider_actual_cost_micros: nil,
      diagnosis: diagnosis_category(event.diagnosis)
    }
  end

  defp current_attempt_row(audit) do
    %{
      id: audit.attempt.id,
      attempt_number: audit.attempt.attempt_number,
      phase: audit.summary.phase,
      route: audit.summary.route.route_id,
      provider: audit.summary.provider.provider,
      model: audit.summary.provider.response_model,
      outcome: audit.summary.outcome,
      wall_time_ms: available_value(audit.summary.timings.wall_elapsed_ms),
      provider_time_ms: available_value(audit.summary.timings.provider_elapsed_ms),
      total_tokens: audit.summary.usage.total_tokens,
      estimated_cost_micros: audit.summary.usage.estimated_cost_micros,
      provider_actual_cost_micros: audit.summary.usage.provider_actual_cost_micros,
      diagnosis: diagnosis_category(audit.diagnosis)
    }
  end

  defp sibling_row(row) do
    %{
      id: row.id,
      attempt_number: row.attempt_number,
      phase: row.workflow_phase,
      route: row.route_id,
      provider: row.provider,
      model: row.model,
      outcome: row.status,
      wall_time_ms: row.wall_time_ms,
      provider_time_ms: row.provider_time_ms,
      total_tokens: row.total_tokens,
      estimated_cost_micros: row.estimated_cost_micros,
      provider_actual_cost_micros: row.provider_actual_cost_micros,
      diagnosis: diagnosis_category(row.diagnosis)
    }
  end

  defp diagnosis_category(%{category: category}), do: category
  defp diagnosis_category(category) when is_binary(category), do: category
  defp diagnosis_category(_diagnosis), do: nil

  defp available_value("unavailable"), do: nil
  defp available_value(value), do: value

  defp positive_integer(value) when is_integer(value) and value > 0, do: {:ok, value}

  defp positive_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _other -> :error
    end
  end

  defp positive_integer(_value), do: :error
end
