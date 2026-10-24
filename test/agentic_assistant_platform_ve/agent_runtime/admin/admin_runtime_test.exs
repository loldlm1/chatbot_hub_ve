defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.AdminRuntimeTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, AdminFixtures, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approval,
    Approvals,
    Effect,
    Message,
    MockClient,
    Runner
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Dispatch, Router, Settlement}
  setup :set_mox_global

  defmodule PlanningClient do
    def stream(_, context, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)

      {:ok, _} =
        Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic admin planning request")

      events =
        case Enum.count(context.messages, &(&1.role == :tool)) do
          0 ->
            call("plan-1", "write_todos", %{
              "todos" => [%{"content" => "Read authorized product", "status" => "in_progress"}]
            })

          1 ->
            call("read-1", "get_resource", %{"resource" => "products", "id" => "prod_test"})

          _ ->
            [
              ReqLLM.StreamEvent.new(
                :text_delta,
                "El producto tiene stock cero y no está disponible."
              ),
              finish(:stop)
            ]
        end

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end

    defp call(id, name, args),
      do: [
        ReqLLM.StreamEvent.new(:tool_call, %{id: id, name: name, arguments: args}),
        finish(:tool_calls)
      ]

    defp finish(reason),
      do:
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: reason}, %{
          provider_meta: %{"status" => "completed"}
        })
  end

  defmodule WriteClient do
    def stream(_, context, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)

      {:ok, _} =
        Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic admin review request")

      events =
        if Enum.any?(context.messages, &(&1.role == :tool)) do
          [ReqLLM.StreamEvent.new(:text_delta, "Etiqueta actualizada."), finish(:stop)]
        else
          [
            ReqLLM.StreamEvent.new(:tool_call, %{
              id: "write-1",
              name: "update_resource",
              arguments: %{
                "resource" => "stock_locations",
                "id" => "sloc_test",
                "attributes" => %{"admin_name" => "QA label"}
              }
            }),
            finish(:tool_calls)
          ]
        end

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end

    defp finish(reason),
      do:
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: reason}, %{
          provider_meta: %{"status" => "completed"}
        })
  end

  defmodule ChildClient do
    def stream(_, context, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)
      lease = Keyword.fetch!(opts, :lease)
      {:ok, _} = Router.start(permit, lease, "synthetic native hosted child request")
      child? = not is_nil(Repo.get!(Run, lease.run_id).parent_id)
      after_tool? = Enum.any?(context.messages, &(&1.role == :tool))

      {events, reason} =
        cond do
          after_tool? ->
            {[
               ReqLLM.StreamEvent.new(:text_delta, "Hechos de lectura verificados: cero y false.")
             ], :stop}

          child? ->
            {[
               ReqLLM.StreamEvent.new(:tool_call, %{
                 id: "child-read",
                 name: "get_resource",
                 arguments: %{"resource" => "products", "id" => "prod_test"}
               })
             ], :tool_calls}

          true ->
            {[
               ReqLLM.StreamEvent.new(:tool_call, %{
                 id: "spawn-read",
                 name: "task",
                 arguments: %{
                   "description" => "Read product facts",
                   "subagent_type" => "read_only"
                 }
               })
             ], :tool_calls}
        end

      finish =
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: reason}, %{
          provider_meta: %{"status" => "completed"}
        })

      {:ok, events ++ [finish], fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  defmodule ChildExecutor do
    def run(lease), do: Runner.run(lease, client: ChildClient)
  end

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime)
    previous_client = Application.get_env(:agentic_assistant_platform_ve, :admin_assistant_client)
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    Application.put_env(:agentic_assistant_platform_ve, :admin_assistant_client, MockClient)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)

      if previous_client,
        do:
          Application.put_env(
            :agentic_assistant_platform_ve,
            :admin_assistant_client,
            previous_client
          ),
        else: Application.delete_env(:agentic_assistant_platform_ve, :admin_assistant_client)
    end)

    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    fixture = AdminFixtures.enqueue(owner)
    AdminFixtures.connect(owner)
    {:ok, lease} = Admission.claim(owner, fixture.run.id)

    Repo.insert!(
      %Message{
        conversation_id: fixture.conversation.id,
        run_id: fixture.run.id,
        role: "user",
        encrypted_content: "Consulta el producto y organiza el trabajo",
        content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      },
      log: false
    )

    projection =
      AdminFixtures.projection(
        fixture.integration,
        fixture.session.actor_id,
        fixture.session.delegation_id
      )

    operation_id = Ecto.UUID.generate()
    {:ok, state} = Agent.start_link(fn -> %{writes: 0} end)

    stub(MockClient, :request, fn _, operation, _, body, _, _ ->
      case operation do
        :authorization ->
          {:ok, projection}

        :preview ->
          {:ok,
           %{
             "operation_id" => operation_id,
             "outcome" => "previewed",
             "action_digest" => String.duplicate("b", 64),
             "approval_nonce" => AdminFixtures.random(),
             "expires_at" => DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 850)),
             "changes" => %{"admin_name" => %{"before" => nil, "after" => "QA label"}},
             "consequence" => "Changes admin and customer pickup labels."
           }}

        :approve ->
          {:ok, %{"operation_id" => operation_id, "outcome" => "approved"}}

        :mcp ->
          result =
            cond do
              body.method == "tools/list" ->
                %{
                  "tools" => [
                    %{
                      "name" => "get_resource",
                      "inputSchema" => %{
                        "type" => "object",
                        "properties" => %{
                          "resource" => %{"type" => "string"},
                          "id" => %{"type" => "string"}
                        },
                        "required" => ["resource", "id"]
                      }
                    },
                    %{
                      "name" => "update_resource",
                      "inputSchema" => %{
                        "type" => "object",
                        "properties" => %{},
                        "required" => []
                      }
                    }
                  ]
                }

              body.params.name == "update_resource" ->
                Agent.update(state, &Map.update!(&1, :writes, fn n -> n + 1 end))

                %{
                  "isError" => false,
                  "structuredContent" => %{"operation_id" => operation_id, "outcome" => "applied"}
                }

              true ->
                %{
                  "isError" => false,
                  "structuredContent" => %{
                    "record" => %{"id" => "prod_test", "stock" => 0, "available" => false}
                  }
                }
            end

          {:ok, %{"jsonrpc" => "2.0", "id" => body.id, "result" => result}}
      end
    end)

    Map.merge(fixture, %{lease: lease, state: state})
  end

  test "BeamWeaver owns native TODO planning, MCP reads and durable completion", f do
    assert {:ok, "completed"} = Runner.run(f.lease, client: PlanningClient)
    assert Repo.get!(Run, f.run.id).status == "completed"
    assert Repo.aggregate(Dispatch, :count) == 3
    assert Repo.get!(Run, f.run.id).tool_calls == 2

    [answer] =
      Repo.all(from(m in Message, where: m.run_id == ^f.run.id and m.role == "assistant"))

    assert answer.encrypted_content =~ "stock cero"
    refute inspect(answer) =~ "stock cero"
    checkpoints = Repo.all(AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore.Row)
    assert checkpoints != []
    refute Enum.any?(checkpoints, &String.contains?(&1.payload, "SYNTHETIC-ADMIN-TEST-KEY"))
  end

  test "a native HITL checkpoint resumes the exact approved tool without repeating the first model call",
       f do
    assert :paused = Runner.run(f.lease, client: WriteClient)
    assert Repo.get!(Run, f.run.id).status == "awaiting_approval"

    refute Repo.exists?(
             from(d in Dispatch,
               where: d.run_id == ^f.run.id and d.status in ["prepared", "in_flight"]
             )
           )

    assert Agent.get(f.state, & &1.writes) == 0
    approval = Repo.one!(Approval)
    assert {:ok, preview} = Approvals.get(f.ref, approval.id)
    assert {:ok, _} = Approvals.decide(f.ref, approval.id, "approve", preview.action_digest)
    assert {:ok, resumed} = Admission.claim({:tenant, f.session.tenant_id}, f.run.id)
    assert {:ok, "completed"} = Runner.run(resumed, client: WriteClient)
    assert Repo.get!(Run, f.run.id).status == "completed"
    assert Repo.get!(Run, f.run.id).tool_calls == 1
    assert Repo.aggregate(Dispatch, :count) == 2
    assert Agent.get(f.state, & &1.writes) == 1
    assert Repo.one!(Effect).status == "applied"
  end

  test "native foreground subagents join durable read-only children with shared root counters",
       f do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      executor: ChildExecutor
    )

    root_task = Task.async(fn -> Runner.run(f.lease, client: ChildClient) end)
    on_exit(fn -> if Process.alive?(root_task.pid), do: Process.exit(root_task.pid, :kill) end)

    AgenticAssistantPlatformVe.AgentRuntime.ClusterCase.await!(fn ->
      Repo.exists?(from(r in Run, where: r.parent_id == ^f.run.id))
    end)

    child = Repo.one!(from(r in Run, where: r.parent_id == ^f.run.id))

    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
               args: %{"run_id" => child.id}
             })

    assert {:ok, "completed"} = Task.await(root_task, 5_000)
    assert Repo.get!(Run, child.id).status == "completed"
    root = Repo.get!(Run, f.run.id)
    assert root.child_count == 1
    assert root.provider_calls == 4
    assert root.tool_calls == 2
    assert Agent.get(f.state, & &1.writes) == 0
  end
end
