defmodule AgenticAssistantPlatformVe.Providers.Admission do
  @moduledoc """
  Per-node request permits shared by answer, summary and fallback calls.

  Each permit monitors its actual owner so cancellation or a crashed wire task
  cannot retain capacity. Limits are fixed when this server starts.
  """

  use GenServer
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @spec acquire(Scope.t(), keyword()) :: {:ok, reference()} | {:error, atom()}
  def acquire(scope, opts \\ [])

  def acquire(%Scope{status: "active", tenant_id: id}, opts) when is_integer(id) and id > 0,
    do: GenServer.call(server(opts), {:acquire, id, self()})

  def acquire(_scope, _opts), do: {:error, :forbidden}

  @spec release(reference(), keyword()) :: :ok
  def release(ref, opts \\ []), do: GenServer.call(server(opts), {:release, ref})

  @spec with_permit(Scope.t(), keyword(), (-> term())) :: term()
  def with_permit(scope, opts \\ [], fun) when is_function(fun, 0) do
    with {:ok, ref} <- acquire(scope, opts) do
      try do
        fun.()
      after
        release(ref, opts)
      end
    end
  end

  @impl true
  def init(opts) do
    config = Application.get_env(:agentic_assistant_platform_ve, :providers, [])
    limits = Keyword.merge(Keyword.get(config, :concurrency, []), opts)

    {:ok,
     %{
       global_limit: positive(limits[:global_limit], 50),
       per_tenant_limit: positive(limits[:per_tenant_limit], 5),
       global_count: 0,
       tenant_counts: %{},
       refs: %{}
     }}
  end

  @impl true
  def handle_call({:acquire, tenant_id, owner}, _from, state) do
    if state.global_count >= state.global_limit or
         Map.get(state.tenant_counts, tenant_id, 0) >= state.per_tenant_limit do
      {:reply, {:error, :capacity_limited}, state}
    else
      ref = make_ref()
      tracked = %{tenant_id: tenant_id, monitor: Process.monitor(owner)}

      state = %{
        state
        | global_count: state.global_count + 1,
          tenant_counts: Map.update(state.tenant_counts, tenant_id, 1, &(&1 + 1)),
          refs: Map.put(state.refs, ref, tracked)
      }

      {:reply, {:ok, ref}, state}
    end
  end

  def handle_call({:release, ref}, _from, state), do: {:reply, :ok, release_ref(state, ref)}

  @impl true
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    ref =
      Enum.find_value(state.refs, fn {ref, tracked} -> if tracked.monitor == monitor, do: ref end)

    {:noreply, release_ref(state, ref)}
  end

  defp release_ref(state, ref) do
    case Map.pop(state.refs, ref) do
      {nil, _} ->
        state

      {%{tenant_id: id, monitor: monitor}, refs} ->
        Process.demonitor(monitor, [:flush])
        remaining = Map.fetch!(state.tenant_counts, id) - 1

        tenants =
          if remaining == 0,
            do: Map.delete(state.tenant_counts, id),
            else: Map.put(state.tenant_counts, id, remaining)

        %{state | refs: refs, tenant_counts: tenants, global_count: state.global_count - 1}
    end
  end

  defp server(opts), do: Keyword.get(opts, :name, __MODULE__)
  defp positive(value, _) when is_integer(value) and value > 0, do: value
  defp positive(_, default), do: default
end
