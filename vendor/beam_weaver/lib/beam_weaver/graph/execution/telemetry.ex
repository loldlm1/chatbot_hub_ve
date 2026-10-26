defmodule BeamWeaver.Graph.Execution.Telemetry do
  @moduledoc false

  @spec execute(atom(), map(), map()) :: :ok
  def execute(event, measurements, metadata) do
    {measurements, metadata} =
      if BeamWeaver.Config.flag?([:tracing, :enabled], true),
        do: {measurements, metadata},
        else: {safe_measurements(measurements), safe_metadata(metadata)}

    if Code.ensure_loaded?(:telemetry) do
      :telemetry.execute([:beam_weaver, :graph, event], measurements, metadata)
    end

    :ok
  end

  # The disabled policy also fences independent graph diagnostics before the
  # first telemetry handler; errors/commands/interrupt state contain private IO.
  defp safe_measurements(measurements) do
    measurements
    |> Map.take([:system_time, :monotonic_time, :duration, :count])
    |> Map.filter(fn
      {:count, value} -> is_integer(value) and value >= 0
      {_key, value} -> is_number(value)
    end)
  end

  defp safe_metadata(metadata) do
    Enum.reduce(metadata, %{}, fn
      {:run_id, value}, acc when is_binary(value) and byte_size(value) == 36 ->
        if Regex.match?(~r/\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/, value),
          do: Map.put(acc, :run_id, value), else: acc

      {:node, value}, acc when value in [:model, :tools, "model", "tools"] ->
        Map.put(acc, :node, value)

      {key, value}, acc when key in [:step, :attempt, :timeout] and is_integer(value) and value >= 0 ->
        Map.put(acc, key, value)

      {:graph, value}, acc when is_binary(value) and byte_size(value) <= 256 ->
        Map.put(acc, :graph_hash, Base.encode16(:crypto.hash(:sha256, value), case: :lower))

      {:error, _value}, acc -> Map.put(acc, :error, :execution_failed)
      _entry, acc -> acc
    end)
  end

  # Emits the first event of a span (`:start`, `:node_start`) and returns its
  # start time for `stop/3`.
  @spec start(atom(), map()) :: integer()
  def start(event, metadata) do
    started_at = System.monotonic_time()
    execute(event, %{system_time: System.system_time(), monotonic_time: started_at}, metadata)
    started_at
  end

  # Ends a span begun at `started_at`; `duration` is in native time units.
  @spec stop(atom(), integer(), map()) :: :ok
  def stop(event, started_at, metadata) do
    stopped_at = System.monotonic_time()

    execute(
      event,
      %{system_time: System.system_time(), monotonic_time: stopped_at, duration: stopped_at - started_at},
      metadata
    )
  end
end
