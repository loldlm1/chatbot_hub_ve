defmodule AgenticAssistantPlatformVe.LLM.ConcurrencyLimiter do
  use GenServer

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @name __MODULE__

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, @name))
  end

  def acquire(%Scope{} = scope, opts \\ []) do
    name = Keyword.get(opts, :name, @name)
    GenServer.call(name, {:acquire, scope.tenant_id, self(), limits(opts)})
  end

  def release(ref, opts \\ []) when is_reference(ref) do
    name = Keyword.get(opts, :name, @name)
    GenServer.cast(name, {:release, ref})
  end

  def with_permit(%Scope{} = scope, opts \\ [], fun) when is_function(fun, 0) do
    case acquire(scope, opts) do
      {:ok, ref} ->
        try do
          fun.()
        after
          release(ref, opts)
        end

      {:error, %Error{} = error} ->
        {:error, error}
    end
  end

  @impl true
  def init(_opts) do
    {:ok, %{global_count: 0, tenant_counts: %{}, refs: %{}}}
  end

  @impl true
  def handle_call({:acquire, tenant_id, owner, limits}, _from, state) do
    cond do
      state.global_count >= limits.global_limit ->
        {:reply, {:error, Error.capacity_limited("LLM global capacity reached")}, state}

      Map.get(state.tenant_counts, tenant_id, 0) >= limits.per_tenant_limit ->
        {:reply, {:error, Error.capacity_limited("LLM tenant capacity reached")}, state}

      true ->
        monitor_ref = Process.monitor(owner)
        ref = make_ref()

        state =
          state
          |> put_in([:refs, ref], %{tenant_id: tenant_id, monitor_ref: monitor_ref})
          |> update_in([:global_count], &(&1 + 1))
          |> update_in([:tenant_counts, tenant_id], &((&1 || 0) + 1))

        {:reply, {:ok, ref}, state}
    end
  end

  @impl true
  def handle_cast({:release, ref}, state) do
    {:noreply, release_ref(state, ref)}
  end

  @impl true
  def handle_info({:DOWN, monitor_ref, :process, _pid, _reason}, state) do
    ref =
      Enum.find_value(state.refs, fn {ref, tracked} ->
        if tracked.monitor_ref == monitor_ref, do: ref
      end)

    {:noreply, release_ref(state, ref)}
  end

  defp release_ref(state, nil), do: state

  defp release_ref(state, ref) do
    case Map.pop(state.refs, ref) do
      {nil, _refs} ->
        state

      {%{tenant_id: tenant_id, monitor_ref: monitor_ref}, refs} ->
        Process.demonitor(monitor_ref, [:flush])

        tenant_count =
          state.tenant_counts
          |> Map.get(tenant_id, 0)
          |> Kernel.-(1)
          |> max(0)

        tenant_counts =
          if tenant_count == 0 do
            Map.delete(state.tenant_counts, tenant_id)
          else
            Map.put(state.tenant_counts, tenant_id, tenant_count)
          end

        %{
          state
          | refs: refs,
            global_count: max(state.global_count - 1, 0),
            tenant_counts: tenant_counts
        }
    end
  end

  defp limits(opts) do
    config =
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:concurrency, [])

    %{
      global_limit: positive_integer(opts[:global_limit] || config[:global_limit], 50),
      per_tenant_limit: positive_integer(opts[:per_tenant_limit] || config[:per_tenant_limit], 5)
    }
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default
end
