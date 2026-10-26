defmodule AgenticAssistantPlatformVe.Providers.Cooldown do
  @moduledoc "Per-node connection pacing and bounded provider rate-limit cooldown."
  use GenServer
  alias AgenticAssistantPlatformVe.Providers.Model

  @maximum 120_000
  @default 30_000

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  def reserve(model, opts \\ []), do: GenServer.call(server(opts), {:reserve, model})
  def check(model, opts \\ []), do: GenServer.call(server(opts), {:check, model})

  def rate_limited(model, retry_after_ms, opts \\ []),
    do: GenServer.call(server(opts), {:rate_limited, model, retry_after_ms})

  def retry_after(headers, now \\ DateTime.utc_now()) do
    value =
      case headers do
        map when is_map(map) ->
          Map.get(map, "retry-after")

        list when is_list(list) ->
          Enum.find_value(Enum.take(list, 64), fn {key, value} ->
            if String.downcase(key) == "retry-after", do: value
          end)

        _ ->
          nil
      end

    value = if is_list(value), do: List.first(value), else: value
    parse_retry_after(value, now)
  rescue
    _ -> nil
  end

  @impl true
  def init(opts) do
    config =
      Application.get_env(:agentic_assistant_platform_ve, :providers, [])
      |> Keyword.get(:provider_pacing, [])

    {:ok,
     %{
       entries: %{},
       clock: Keyword.get(opts, :clock, fn -> System.monotonic_time(:millisecond) end),
       config: config,
       min_gap: opts[:min_gap_ms]
     }}
  end

  @impl true
  def handle_call({:check, %Model{} = model}, _from, state) do
    now = state.clock.()
    entry = state.entries[{model.tenant_id, model.connection_id}]
    result = if entry && entry.cooldown > now, do: {:error, :provider_cooldown}, else: :ok
    {:reply, result, state}
  end

  def handle_call({:reserve, %Model{} = model}, _from, state) do
    now = state.clock.()
    entries = prune(state.entries, now)
    key = {model.tenant_id, model.connection_id}
    entry = Map.get(entries, key, %{next: now, cooldown: now})
    gap = min_gap(state, model.provider)
    wait = max(entry.next - now, 0)

    cond do
      entry.cooldown > now ->
        {:reply, {:error, :provider_cooldown}, %{state | entries: entries}}

      wait + gap > @maximum ->
        {:reply, {:error, :capacity_limited}, %{state | entries: entries}}

      map_size(entries) >= 10_000 and not Map.has_key?(entries, key) ->
        {:reply, {:error, :capacity_limited}, %{state | entries: entries}}

      true ->
        entry = %{entry | next: now + wait + gap}
        {:reply, {:ok, wait}, %{state | entries: Map.put(entries, key, entry)}}
    end
  end

  def handle_call({:rate_limited, %Model{} = model, retry}, _from, state) do
    now = state.clock.()
    entries = prune(state.entries, now)
    key = {model.tenant_id, model.connection_id}
    entry = Map.get(entries, key, %{next: now, cooldown: now})

    duration =
      case retry do
        ms when is_integer(ms) and ms > 0 -> min(ms, cooldown_max(state, model.provider))
        _ -> cooldown_default(state, model.provider)
      end

    entry = %{entry | cooldown: max(entry.cooldown, now + duration)}

    if map_size(entries) < 10_000 or Map.has_key?(entries, key) do
      {:reply, :ok, %{state | entries: Map.put(entries, key, entry)}}
    else
      {:reply, {:error, :capacity_limited}, %{state | entries: entries}}
    end
  end

  defp min_gap(%{min_gap: gap}, _) when is_integer(gap) and gap >= 0, do: min(gap, @maximum)

  defp min_gap(state, provider) do
    if state.config[:enabled] do
      config = Keyword.get(state.config[:providers] || [], provider, [])
      bounded(config[:min_gap_ms] || state.config[:default_min_gap_ms], 0)
    else
      0
    end
  end

  defp cooldown_default(state, provider),
    do:
      min(
        cooldown_setting(state, provider, :fallback_ms, @default),
        cooldown_max(state, provider)
      )

  defp cooldown_max(state, provider), do: cooldown_setting(state, provider, :max_ms, @maximum)

  defp cooldown_setting(state, provider, key, default) do
    specific =
      Keyword.get(state.config[:providers] || [], provider, []) |> Keyword.get(:cooldown, [])

    global = Keyword.get(state.config, :cooldown, [])
    bounded(specific[key] || global[key], default)
  end

  defp bounded(ms, _) when is_integer(ms) and ms >= 0, do: min(ms, @maximum)
  defp bounded(_, default), do: default

  defp prune(entries, now),
    do: Map.reject(entries, fn {_, entry} -> entry.next <= now and entry.cooldown <= now end)

  defp server(opts), do: Keyword.get(opts, :name, __MODULE__)

  defp parse_retry_after(value, now) when is_binary(value) and byte_size(value) <= 128 do
    case Integer.parse(value) do
      {seconds, ""} when seconds >= 0 ->
        min(seconds * 1_000, @maximum)

      _ ->
        with {{_, _, _}, {_, _, _}} = date <-
               :httpd_util.convert_request_date(String.to_charlist(value)),
             {:ok, naive} <- NaiveDateTime.from_erl(date),
             {:ok, timestamp} <- DateTime.from_naive(naive, "Etc/UTC") do
          min(max(DateTime.diff(timestamp, now, :millisecond), 0), @maximum)
        else
          _ -> nil
        end
    end
  end

  defp parse_retry_after(_, _), do: nil
end
