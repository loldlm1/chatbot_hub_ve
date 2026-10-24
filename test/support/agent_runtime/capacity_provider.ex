defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityProvider do
  @moduledoc false
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Limits, Run, RunWorker, Runner}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement}

  # Test-only, node-local coordination. Admission and permits still use PostgreSQL.
  def start do
    {:ok, _} =
      Agent.start(
        fn ->
          :ets.new(__MODULE__.Metrics, [:named_table, :public, :set, write_concurrency: true])
          %{released: false, observations: %{}, workers: []}
        end,
        name: __MODULE__
      )

    if Repo.config()[:pool] == DBConnection.ConnectionPool do
      :ok =
        :telemetry.attach(
          __MODULE__,
          [:agentic_assistant_platform_ve, :repo, :query],
          &__MODULE__.measure_query/4,
          nil
        )
    end

    :ok
  end

  def wave do
    Agent.update(__MODULE__, &%{&1 | released: false, observations: %{}, workers: []})
  end

  def release, do: Agent.update(__MODULE__, &%{&1 | released: true})
  def observations, do: Agent.get(__MODULE__, & &1.observations)

  def start_runs(ids) do
    for id <- ids do
      {:ok, pid} = Task.start(fn -> perform(id) end)
      Agent.update(__MODULE__, &%{&1 | workers: [pid | &1.workers]})
    end

    :ok
  end

  # The controlled runner honors only the worker's native Oban snooze result.
  # It rereads current authority on retry; Run's original queue deadline stays fixed.
  # Native scheduling/recovery itself is covered by the separate Oban cluster test.
  defp perform(id) do
    case RunWorker.perform(%Oban.Job{args: %{"run_id" => id}}) do
      {:snooze, seconds} ->
        Process.sleep(seconds * 1_000)
        perform(id)

      result ->
        result
    end
  end

  def idle?,
    do: Agent.get(__MODULE__, &Enum.all?(&1.workers, fn pid -> not Process.alive?(pid) end))

  def sample do
    before = System.monotonic_time(:microsecond)
    %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)

    %{
      os_pid: System.pid(),
      backend_pid: backend,
      pool_size: Repo.config()[:pool_size],
      schedulers: System.schedulers_online(),
      available_logical_cpus: :erlang.system_info(:logical_processors_available),
      memory_bytes: :erlang.memory(:total),
      database_roundtrip_us: System.monotonic_time(:microsecond) - before,
      database_queries:
        :ets.tab2list(__MODULE__.Metrics)
        |> Enum.map(fn {operation, count, query, queue} ->
          %{
            operation: operation,
            count: count,
            query_us: System.convert_time_unit(query, :native, :microsecond),
            queue_us: System.convert_time_unit(queue, :native, :microsecond)
          }
        end)
    }
  end

  def measure_query(_event, measurements, metadata, _config) do
    # Aggregate timing only; never retain SQL, params, results or payloads.
    operation =
      cond do
        String.contains?(metadata.query, "pg_advisory_xact_lock_shared") ->
          "shared_gate"

        String.contains?(metadata.query, "pg_try_advisory_xact_lock") ->
          "root_capacity_try_gate"

        String.contains?(metadata.query, "pg_advisory_xact_lock") ->
          case metadata.params do
            [7_866_359_102] -> "root_capacity_gate"
            [7_866_359_103] -> "provider_capacity_gate"
            [7_866_359, _] -> "invocation_gate"
            _ -> "exclusive_gate"
          end

        true ->
          metadata.source || "transaction_or_clock"
      end

    :ets.update_counter(
      __MODULE__.Metrics,
      operation,
      [{2, 1}, {3, measurements[:query_time] || 0}, {4, measurements[:queue_time] || 0}],
      {operation, 0, 0, 0}
    )

    :ok
  end

  def stream(_, context, opts) do
    permit = Keyword.fetch!(opts, :dispatch_permit)
    lease = Keyword.fetch!(opts, :lease)
    {:ok, _} = Router.start(permit, lease, "SYNTHETIC-CAPACITY-REQUEST")
    run = Repo.get!(Run, lease.run_id, log: false)
    tools = Enum.filter(context.messages, &(&1.role == :tool))
    {events, first?} = events(run, tools)

    stream =
      Stream.resource(
        fn -> {events, 0} end,
        fn
          {[], _} ->
            {:halt, nil}

          {[event | rest], 0} ->
            {[event], {rest, 1}}

          {[event | rest], index} ->
            if first? and index == 1 do
              # active_until is fixed at claim; updated_at changes on heartbeat.
              true = is_nil(run.remaining_active_ms)

              admitted =
                DateTime.add(run.active_until, -Limits.active_ms(run.profile), :millisecond)

              observed = DateTime.utc_now()
              latency = DateTime.diff(observed, admitted, :microsecond)

              Agent.update(__MODULE__, fn state ->
                %{
                  state
                  | observations:
                      Map.put(state.observations, run.id, %{
                        latency_us: latency,
                        queue_us: DateTime.diff(admitted, run.inserted_at, :microsecond),
                        enqueue_first_event_us:
                          DateTime.diff(observed, run.inserted_at, :microsecond),
                        profile: run.profile,
                        dispatch_id: permit.id
                      })
                }
              end)

              await_release(System.monotonic_time(:millisecond) + 30_000)
            end

            Process.sleep(250)
            {[event], {rest, index + 1}}
        end,
        fn _ -> :ok end
      )

    {:ok, stream, fn outcome -> Settlement.close(permit, outcome) end}
  end

  defp await_release(deadline) do
    unless Agent.get(__MODULE__, & &1.released) do
      if System.monotonic_time(:millisecond) >= deadline, do: raise("capacity barrier expired")
      Process.sleep(20)
      await_release(deadline)
    end
  end

  defp events(%{profile: "storefront"}, []) do
    {call("catalog_search", %{"query" => "Zapatos capacidad"}), true}
  end

  defp events(%{profile: "storefront"}, tools) do
    tool = List.last(tools)
    body = Enum.map_join(tool.content, &(&1.text || "")) |> Jason.decode!()
    [%{"reference" => reference, "price" => "0.00", "in_stock" => false}] = body["products"]

    answer =
      Jason.encode!(%{
        answer_text: "Opción verificada: cero y false.",
        card_mode: "related",
        selected_citation_keys: [reference]
      })

    {answer_events(answer), false}
  end

  defp events(%{profile: "admin"}, []) do
    {call("write_todos", %{
       "todos" => [%{"content" => "Consultar producto autorizado", "status" => "in_progress"}]
     }), true}
  end

  defp events(%{profile: "admin"}, [_]) do
    {call("get_resource", %{"resource" => "products", "id" => "capacity_product"}), false}
  end

  defp events(%{profile: "admin"}, tools) do
    tool = List.last(tools)
    true = tool.name == "get_resource"

    %{"record" => %{"id" => "capacity_product", "stock" => 0, "available" => false}} =
      Enum.map_join(tool.content, &(&1.text || "")) |> Jason.decode!()

    {answer_events("Consulta autorizada: stock cero y disponible false."), false}
  end

  defp call(name, arguments) do
    id = "capacity-#{name}"

    [
      ReqLLM.StreamEvent.new(:tool_call_start, %{id: id, index: 0, name: name}),
      ReqLLM.StreamEvent.new(:tool_call_delta, %{index: 0, fragment: Jason.encode!(arguments)}),
      ReqLLM.StreamEvent.new(:tool_call, %{id: id, name: name, arguments: arguments}),
      finish(:tool_calls)
    ]
  end

  defp answer_events(answer) do
    chunks = String.graphemes(answer) |> Enum.chunk_every(16) |> Enum.map(&Enum.join/1)
    Enum.map(chunks, &ReqLLM.StreamEvent.new(:text_delta, &1)) ++ [finish(:stop)]
  end

  defp finish(reason),
    do:
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: reason}, %{
        provider_meta: %{"status" => "completed"}
      })

  defmodule Executor do
    @moduledoc false
    def run(lease),
      do: Runner.run(lease, client: AgenticAssistantPlatformVe.AgentRuntime.CapacityProvider)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityCommerce do
  @moduledoc false
  @behaviour AgenticAssistantPlatformVe.Ecommerce.Provider
  alias AgenticAssistantPlatformVe.{Ecommerce, Repo}
  import Ecto.Query

  def live_facts(connection, identifiers, _) do
    scope = connection.scope

    true =
      String.starts_with?(
        Repo.get!(AgenticAssistantPlatformVe.Tenants.Tenant, scope.tenant_id).name,
        "Owned capacity "
      )

    [product] =
      Repo.all(
        from(p in AgenticAssistantPlatformVe.Catalog.ProductDocument,
          where: p.tenant_id == ^scope.tenant_id
        ),
        log: false
      )

    [%{external_id: id}] = identifiers
    true = id == product.external_id
    # Real tool wait outside transactions; native live-fact/evidence path is retained.
    Process.sleep(500)

    {:ok,
     [
       %Ecommerce.LiveFact{
         external_id: id,
         updated_at: DateTime.utc_now(),
         price: "0.00",
         currency: "USD",
         in_stock: false,
         available: false,
         purchasable: false
       }
     ]}
  end

  def health(_, _), do: fixture_only()
  def profile(_, _), do: fixture_only()
  def list_products(_, _), do: fixture_only()
  def get_product(_, _, _), do: fixture_only()
  def list_policies(_, _), do: fixture_only()

  defp fixture_only,
    do: {:error, Ecommerce.Error.invalid_response(%{reason: :capacity_fixture_only})}
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityAdminClient do
  @moduledoc false
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Admin.Client
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{AdminFixtures, Admin.StaffSession}

  def request(integration, operation, id, body, bearer, _) do
    session = Repo.get_by!(StaffSession, [integration_id: integration.id], log: false)
    %{"access_token" => expected} = Jason.decode!(session.encrypted_grant)
    true = expected == bearer

    true =
      String.starts_with?(
        Repo.get!(AgenticAssistantPlatformVe.Tenants.Tenant, integration.tenant_id).name,
        "Owned capacity "
      )

    respond(operation, id, body, integration, session)
  end

  defp respond(:authorization, id, _, integration, session) do
    true = id == session.delegation_id
    {:ok, AdminFixtures.projection(integration, session.actor_id, id)}
  end

  defp respond(:mcp, _, %{method: "tools/list"} = body, _, _) do
    rpc(body, %{
      "tools" => [
        %{
          "name" => "get_resource",
          "inputSchema" => %{
            "type" => "object",
            "properties" => %{"resource" => %{"type" => "string"}, "id" => %{"type" => "string"}},
            "required" => ["resource", "id"]
          }
        }
      ]
    })
  end

  defp respond(
         :mcp,
         _,
         %{
           method: "tools/call",
           params: %{
             name: "get_resource",
             arguments: %{"resource" => "products", "id" => "capacity_product"}
           }
         } = body,
         _,
         _
       ) do
    Process.sleep(500)

    rpc(body, %{
      "isError" => false,
      "structuredContent" => %{
        "record" => %{
          "id" => "capacity_product",
          "stock" => 0,
          "available" => false
        }
      }
    })
  end

  defp respond(_, _, _, _, _), do: {:error, :capacity_fixture_only}
  defp rpc(body, result), do: {:ok, %{"jsonrpc" => "2.0", "id" => body.id, "result" => result}}
end
