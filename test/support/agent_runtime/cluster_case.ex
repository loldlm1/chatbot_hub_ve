defmodule AgenticAssistantPlatformVe.AgentRuntime.ClusterCase do
  @moduledoc false
  alias AgenticAssistantPlatformVe.Repo

  # The generated production release uses embedded code loading. Plain erl peers
  # are interactive; load the agent application modules before admitting work.
  # This executes no graph, provider request, fixture run or authorization cache.
  def preload_release_modules do
    started = System.monotonic_time(:microsecond)

    modules =
      [:agentic_assistant_platform_ve, :beam_weaver, :req_llm, :jsv]
      |> Enum.flat_map(fn app ->
        Application.spec(app, :modules) || raise "missing agent application"
      end)
      |> Enum.uniq()

    :ok = :code.ensure_modules_loaded(modules)
    %{modules: length(modules), elapsed_us: System.monotonic_time(:microsecond) - started}
  end

  def start_peer!(runtime_config, repo_options \\ []) do
    unless Repo.config()[:pool] == DBConnection.ConnectionPool,
      do: raise("cluster proof requires its separate owned database and shared pool")

    paths = :code.get_path()
    args = [~c"+S", ~c"2", ~c"-pa" | paths]

    {:ok, peer, _node} =
      :peer.start_link(%{
        connection: :standard_io,
        exec: String.to_charlist(System.find_executable("erl")),
        args: args,
        wait_boot: 60_000
      })

    Process.unlink(peer)

    try do
      {:ok, _} = :peer.call(peer, :application, :ensure_all_started, [:elixir])

      env =
        Application.loaded_applications()
        |> Enum.map(fn {app, _, _} -> {app, Application.get_all_env(app)} end)

      :ok = :peer.call(peer, Application, :put_all_env, [env, [persistent: true]])

      repo_config = Application.fetch_env!(:agentic_assistant_platform_ve, Repo)

      :ok =
        :peer.call(peer, Application, :put_env, [
          :agentic_assistant_platform_ve,
          Repo,
          Keyword.merge(repo_config, repo_options),
          [persistent: true]
        ])

      :ok =
        :peer.call(peer, Application, :put_env, [
          :agentic_assistant_platform_ve,
          :agent_runtime,
          runtime_config,
          [persistent: true]
        ])

      {:ok, _} =
        :peer.call(
          peer,
          Application,
          :ensure_all_started,
          [:agentic_assistant_platform_ve],
          60_000
        )

      peer
    catch
      kind, reason ->
        stop_peer(peer)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  def stop_peer(peer) do
    if Process.alive?(peer), do: :peer.stop(peer), else: :ok
  catch
    :exit, reason -> if Process.alive?(peer), do: exit(reason), else: :ok
  end

  def start_workers!(peer) do
    :ok = :peer.call(peer, __MODULE__, :start_workers, [])
  end

  def start_workers do
    opts = [
      name: :agent_cluster_oban,
      repo: Repo,
      testing: :disabled,
      queues: [agents: 2],
      plugins: [],
      stage_interval: 100
    ]

    {:ok, pid} = Oban.start_link(opts)
    Process.unlink(pid)
    :ok
  end

  def identity do
    %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
    %{os_pid: System.pid(), backend_pid: backend}
  end

  def await!(fun, timeout_ms \\ 15_000) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    await_until!(fun, deadline)
  end

  defp await_until!(fun, deadline) do
    case fun.() do
      false ->
        if System.monotonic_time(:millisecond) >= deadline,
          do: raise("cluster condition timed out")

        receive do
        after
          50 -> await_until!(fun, deadline)
        end

      nil ->
        await_until!(fn -> fun.() || false end, deadline)

      value ->
        value
    end
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.ClusterExecutor do
  @moduledoc false
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore
  alias BeamWeaver.Checkpoint

  def run(lease) do
    saver = CheckpointStore.new(lease)
    config = %{"configurable" => %{"thread_id" => lease.run_id}}

    case Checkpoint.fetch_tuple(saver, config) do
      {:ok, nil} ->
        {:ok, _} = AgentRuntime.emit(lease, "status", %{"status" => "running"})

        checkpoint = %{
          "v" => 1,
          "id" => "simulated-dispatch-completed",
          "channel_values" => %{"result" => "synthetic"},
          "channel_versions" => %{},
          "versions_seen" => %{}
        }

        {:ok, _} = Checkpoint.put(saver, config, checkpoint, %{}, %{})

      {:ok, _tuple} ->
        :ok
    end

    if Application.get_env(:agentic_assistant_platform_ve, :agent_runtime)[:cluster_hold?] do
      receive do
        :finish -> {:ok, "completed"}
      after
        30_000 -> {:error, :fixture_timeout}
      end
    else
      {:ok, "completed"}
    end
  end
end
