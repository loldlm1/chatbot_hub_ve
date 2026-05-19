defmodule ChatbotHubVe.LLM.ProviderPacer do
  @moduledoc """
  Coordinates short provider-request gaps per tenant/provider/route.

  This complements the concurrency limiter: concurrency controls how many calls
  can run; pacing controls how quickly calls are started for providers that
  enforce short-interval request limits.
  """

  use GenServer

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ProviderCorrelation
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.Tenants.Scope

  @name __MODULE__

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, @name))
  end

  def reserve(%Scope{} = scope, route, opts \\ []) do
    provider = provider_name(route)
    min_gap_ms = min_gap_ms(provider, opts)

    if min_gap_ms > 0 do
      key = pacing_key(scope, route, provider)
      name = Keyword.get(opts, :provider_pacer_name, @name)

      case GenServer.call(name, {:reserve, key, min_gap_ms}) do
        {:ok, wait_ms} ->
          metadata = ProviderCorrelation.pacing(wait_ms, min_gap_ms, key)
          {:ok, metadata, wait_ms}

        {:error, %Error{} = error} ->
          {:error, error}
      end
    else
      {:ok, ProviderCorrelation.pacing(0, 0, nil), 0}
    end
  end

  def with_pacing(%Scope{} = scope, route, opts, fun) when is_function(fun, 0) do
    with {:ok, pacing_metadata, wait_ms} <- reserve(scope, route, opts) do
      if wait_ms > 0, do: sleep(wait_ms, opts)

      fun.()
      |> merge_result_metadata(pacing_metadata)
    end
  end

  def merge_result_metadata({:ok, %Response{} = response}, metadata) do
    {:ok, %{response | metadata: ProviderCorrelation.merge_metadata(response.metadata, metadata)}}
  end

  def merge_result_metadata({:error, %Error{} = error}, metadata) do
    {:error, %{error | metadata: ProviderCorrelation.merge_metadata(error.metadata, metadata)}}
  end

  def merge_result_metadata(result, _metadata), do: result

  @impl true
  def init(_opts) do
    {:ok, %{next_allowed_at: %{}}}
  end

  @impl true
  def handle_call({:reserve, key, min_gap_ms}, _from, state)
      when is_binary(key) and is_integer(min_gap_ms) and min_gap_ms > 0 do
    now = System.monotonic_time(:millisecond)
    next_allowed_at = Map.get(state.next_allowed_at, key, now)
    wait_ms = max(next_allowed_at - now, 0)
    reserved_at = now + wait_ms
    next_allowed_at = reserved_at + min_gap_ms

    state = put_in(state, [:next_allowed_at, key], next_allowed_at)
    {:reply, {:ok, wait_ms}, prune_state(state, now)}
  end

  def handle_call(_message, _from, state) do
    {:reply, {:error, Error.invalid_request("Invalid provider pacing request")}, state}
  end

  defp prune_state(state, now) do
    next_allowed_at =
      state.next_allowed_at
      |> Enum.reject(fn {_key, next_allowed_at} -> next_allowed_at < now - 60_000 end)
      |> Map.new()

    %{state | next_allowed_at: next_allowed_at}
  end

  defp sleep(wait_ms, opts) do
    sleep_fun = Keyword.get(opts, :provider_pacer_sleep, &Process.sleep/1)
    sleep_fun.(wait_ms)
  end

  defp min_gap_ms(provider, opts) do
    cond do
      opts[:provider_pacing] == false ->
        0

      is_integer(opts[:provider_min_gap_ms]) ->
        max(opts[:provider_min_gap_ms], 0)

      true ->
        configured_min_gap_ms(provider)
    end
  end

  defp configured_min_gap_ms(provider) do
    config =
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:provider_pacing, [])

    if Keyword.get(config, :enabled, false) do
      providers = Keyword.get(config, :providers, [])
      provider_config = Keyword.get(providers, provider_atom(provider), [])

      provider_config[:min_gap_ms] ||
        config[:default_min_gap_ms] ||
        0
    else
      0
    end
    |> normalize_gap()
  end

  defp normalize_gap(value) when is_integer(value) and value > 0, do: value
  defp normalize_gap(_value), do: 0

  defp provider_atom(provider) when is_binary(provider) do
    String.to_existing_atom(provider)
  rescue
    ArgumentError -> :unknown
  end

  defp provider_atom(provider) when is_atom(provider), do: provider
  defp provider_atom(_provider), do: :unknown

  defp provider_name(%{provider_name: provider}) when is_binary(provider), do: provider
  defp provider_name(%{provider: provider}) when is_binary(provider), do: provider
  defp provider_name(%{provider: provider}) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_name(_route), do: "unknown"

  defp pacing_key(%Scope{} = scope, route, provider) do
    route_id =
      route_metadata(route)["route_id"] ||
        Map.get(route, :model) ||
        "unknown"

    "tenant:#{scope.tenant_id}:#{provider}:#{route_id}"
  end

  defp route_metadata(%{request: %Request{metadata: metadata}}) when is_map(metadata),
    do: metadata

  defp route_metadata(%{request: %{metadata: metadata}}) when is_map(metadata), do: metadata
  defp route_metadata(_route), do: %{}
end
