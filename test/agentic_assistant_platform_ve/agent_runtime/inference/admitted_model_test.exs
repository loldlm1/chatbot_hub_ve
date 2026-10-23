defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.AdmittedModelTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    AdmittedModel,
    Allowances,
    Connections,
    Dispatch,
    ProfileProof,
    ProviderConnection,
    Router,
    Settlement
  }

  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  defmodule Probe do
    use BeamWeaver.Tool
    name("probe")
    description("Read a synthetic zero and false fact")

    schema do
      field :query, :string
    end

    injected(:context, :context)
    @impl true
    def invoke(_, %{"query" => "zero", context: %{owner: owner}}, _) do
      send(owner, :native_tool)
      {:ok, %{"available" => false, "stock" => 0}}
    end
  end

  defmodule Client do
    def stream(_model, context, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)
      lease = Keyword.fetch!(opts, :lease)
      owner = Keyword.fetch!(opts, :test_owner)
      {:ok, _} = Router.start(permit, lease, "synthetic admitted request")
      send(owner, {:dispatch, permit.id, context})

      events =
        case Keyword.fetch!(opts, :test_events) do
          :native_loop ->
            if Enum.any?(context.messages, &(&1.role == :tool)) do
              completed("zero remains unavailable")
            else
              [
                ReqLLM.StreamEvent.new(:tool_call, %{
                  id: "read-zero",
                  name: "probe",
                  arguments: %{"query" => "zero"}
                }),
                ReqLLM.StreamEvent.new(:finish, %{finish_reason: :tool_calls}, %{
                  provider_meta: %{"status" => "completed"}
                })
              ]
            end

          :fallback ->
            if permit.provider == :openai do
              [ReqLLM.StreamEvent.new(:error, %{status: 429})]
            else
              {:ok, _} = Settlement.observe(permit, "synthetic-#{permit.id}", "0")
              completed("fallback")
            end

          events ->
            events
        end

      {:ok, events,
       fn outcome ->
         Settlement.close(permit, outcome)
         send(owner, {:closed, permit.id})
       end}
    end

    defp completed(text),
      do: [
        ReqLLM.StreamEvent.new(:text_delta, text),
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
          provider_meta: %{"status" => "completed"}
        })
      ]
  end

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    session = chat_session_fixture(scope)

    {:ok, run} =
      AgentRuntime.enqueue(owner, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(owner, run.id)

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    {:ok, public} = Connections.put_api_key(ref, owner, :openai, "PRIVATE-NATIVE-CALLBACK")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/model", "reasoning" => "low", "context_window" => 16_384}

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"storefront" => selection},
      proofs: %{"storefront" => proof}
    )
    |> Repo.update!()

    model = AdmittedModel.new(lease, input_tokens: 12_000, max_tokens: 100, client: Client)
    %{model: model, run: run, lease: lease, ref: ref, scope: owner}
  end

  test "each native model invocation receives a fresh one-use admitted dispatch", f do
    opts = [test_owner: self(), test_events: completed("safe")]

    assert {:ok, message} =
             BeamWeaver.Core.ChatModel.invoke(f.model, [Message.user("first")], opts)

    assert Message.text(message) == "safe"
    assert_receive {:dispatch, first, _}
    assert_receive {:closed, ^first}
    assert {:ok, _} = BeamWeaver.Core.ChatModel.invoke(f.model, [Message.user("second")], opts)
    assert_receive {:dispatch, second, _}
    assert_receive {:closed, ^second}
    refute first == second
    assert Repo.get!(Run, f.run.id).provider_calls == 2
    assert Repo.get!(Dispatch, first).status == "finished"
    refute inspect(f.model) =~ "PRIVATE"
  end

  test "partial consumption closes the actual dispatch and prevents success", f do
    assert {:ok, stream} =
             AdmittedModel.stream_typed_events(f.model, [Message.user("first")],
               test_owner: self(),
               test_events: completed("partial")
             )

    assert [%{event: %Events.Token{text: "partial"}}] = Enum.take(stream, 1)
    assert_receive {:dispatch, id, _}
    assert_receive {:closed, ^id}
    assert Repo.get!(Dispatch, id).outcome == "incomplete"
  end

  test "post-admission message rejection releases every unsent capability", f do
    assert {:ok, stream} =
             AdmittedModel.stream_typed_events(f.model, [nil],
               test_owner: self(),
               test_events: completed("unsafe")
             )

    assert [%{event: %Events.Error{}}] = Enum.to_list(stream)
    refute_received {:dispatch, _, _}

    assert Repo.aggregate(
             from(d in Dispatch, where: d.run_id == ^f.run.id and d.status == "prepared"),
             :count
           ) == 0

    assert Repo.get!(Run, f.run.id).provider_calls == 0
  end

  test "pre-content fallback closes the first send, shares the invocation and stays sticky", f do
    old = Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, old)
    end)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "1",
        completion_usd_per_million: "1",
        request_usd: "0",
        max_input_tokens: 16_384,
        max_tokens: 100,
        charged_output_bound: 100,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    {:ok, public} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-FALLBACK")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/model", "reasoning" => "low", "context_window" => 16_384}

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"storefront" => selection},
      proofs: %{"storefront" => proof}
    )
    |> Repo.update!()

    {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    opts = [test_owner: self(), test_events: :fallback, trace?: false]
    assert {:ok, result} = BeamWeaver.Core.ChatModel.invoke(f.model, "quota", opts)
    assert Message.text(result) == "fallback"
    assert_receive {:dispatch, first, _}
    assert_receive {:closed, ^first}
    assert_receive {:dispatch, second, _}
    assert_receive {:closed, ^second}
    a = Repo.get!(Dispatch, first)
    b = Repo.get!(Dispatch, second)
    assert {a.provider, a.attempt, b.provider, b.attempt} == {"openai", 1, "openrouter", 2}
    assert a.invocation_id == b.invocation_id
    assert {:ok, _} = BeamWeaver.Core.ChatModel.invoke(f.model, "next callback", opts)
    assert_receive {:dispatch, third, _}
    assert_receive {:closed, ^third}
    assert Repo.get!(Dispatch, third).provider == "openrouter"
    refute_received {:dispatch, _, _}
    assert {:ok, %{held_micros: 0, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  test "a streamed tool fragment prevents a retry just like a text token", f do
    events = [
      ReqLLM.StreamEvent.new(:tool_call_start, %{id: "fragment", index: 0, name: "probe"}),
      ReqLLM.StreamEvent.new(:tool_call_delta, %{index: 0, fragment: "{"}),
      ReqLLM.StreamEvent.new(:error, %{status: 503})
    ]

    {:ok, stream} =
      AdmittedModel.stream_typed_events(f.model, [Message.user("read")],
        test_owner: self(),
        test_events: events
      )

    result = Enum.to_list(stream)
    assert Enum.any?(result, &match?(%{event: %Events.ToolCallChunk{}}, &1))
    assert Enum.any?(result, &match?(%{event: %Events.Error{}}, &1))
    assert_receive {:dispatch, id, _}
    assert_receive {:closed, ^id}
    refute_received {:dispatch, _, _}
    assert Repo.get!(Run, f.run.id).provider_calls == 1
  end

  test "a stale lease and model override cannot dispatch", f do
    assert {:error, :model_override_forbidden} =
             AdmittedModel.resolve_invocation_model(f.model, model: "other")

    assert {:ok, _} = AgentRuntime.finish(f.lease, "completed")

    assert {:ok, stream} =
             AdmittedModel.stream_typed_events(f.model, [Message.user("stale")],
               test_owner: self(),
               test_events: completed("unsafe")
             )

    assert [%{event: %Events.Error{}}] = Enum.to_list(stream)
    refute_received {:dispatch, _, _}
  end

  test "the genuine native agent obtains a new permit after its tool node", f do
    assert {:ok, agent} =
             BeamWeaver.Agent.build(
               model: f.model,
               tools: [Probe],
               validate_tools: true,
               recursion_limit: 12,
               tool_timeout: 5_000,
               step_timeout: 10_000,
               run_timeout: 30_000
             )

    assert {:ok, result} =
             BeamWeaver.Agent.invoke(agent, %{messages: [Message.user("Find zero")]},
               context: %{owner: self()},
               model_opts: [test_owner: self(), test_events: :native_loop]
             )

    assert_received :native_tool
    assert_receive {:dispatch, first, _}
    assert_receive {:closed, ^first}
    assert_receive {:dispatch, second, _}
    assert_receive {:closed, ^second}
    refute first == second
    assert Repo.get!(Run, f.run.id).provider_calls == 2
    assert Message.text(List.last(result.messages)) == "zero remains unavailable"
    tool = Enum.find(result.messages, &(&1.role == :tool))
    assert Jason.decode!(Message.text(tool)) == %{"available" => false, "stock" => 0}
  end

  test "failure after a partial token never dispatches a retry", f do
    events = [
      ReqLLM.StreamEvent.new(:text_delta, "partial"),
      ReqLLM.StreamEvent.new(:error, %{status: 503})
    ]

    assert {:ok, stream} =
             AdmittedModel.stream_typed_events(f.model, [Message.user("first")],
               test_owner: self(),
               test_events: events
             )

    result = Enum.to_list(stream)
    assert Enum.any?(result, &match?(%{event: %Events.Error{error: :provider_unavailable}}, &1))
    refute Enum.any?(result, &match?(%{event: %Events.Done{}}, &1))
    assert_receive {:dispatch, first, _}
    assert_receive {:closed, ^first}
    refute_received {:dispatch, _, _}
    assert Repo.get!(Run, f.run.id).provider_calls == 1
  end

  test "native agent resumes a PostgreSQL tool checkpoint with a new fence and fresh permit", f do
    alias AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore

    build = fn model, saver ->
      BeamWeaver.Agent.build(
        model: model,
        tools: [Probe],
        validate_tools: true,
        checkpointer: saver,
        interrupt_before: [:tools],
        recursion_limit: 12,
        tool_timeout: 5_000,
        step_timeout: 10_000,
        run_timeout: 30_000
      )
    end

    saver = CheckpointStore.new(f.lease)
    assert {:ok, agent} = build.(f.model, saver)

    opts = [
      config: %{"configurable" => %{"thread_id" => f.run.id}},
      context: %{owner: self()},
      model_opts: [test_owner: self(), test_events: :native_loop]
    ]

    assert {:interrupted, paused} =
             BeamWeaver.Agent.stream_events(agent, %{messages: [Message.user("Find zero")]}, opts)

    assert paused.nodes == ["tools"]
    assert_receive {:dispatch, first, _}
    assert_receive {:closed, ^first}
    refute_received :native_tool

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [lease_until: ~U[2020-01-01 00:00:00.000000Z]]
    )

    assert {:ok, _} = Admission.recover(f.lease.scope, f.run.id)
    assert {:ok, replacement} = Admission.claim(f.lease.scope, f.run.id)
    assert {:error, :stale_execution} = BeamWeaver.Checkpoint.fetch_tuple(saver, paused.config)

    replacement_model =
      AdmittedModel.new(replacement, input_tokens: 12_000, max_tokens: 100, client: Client)

    assert {:ok, resumed} = build.(replacement_model, CheckpointStore.new(replacement))

    assert {:ok, result} =
             BeamWeaver.Agent.resume(resumed, nil, Keyword.put(opts, :config, paused.config))

    assert_receive :native_tool
    assert_receive {:dispatch, second, context}
    assert_receive {:closed, ^second}
    assert Enum.any?(context.messages, &(&1.role == :tool))
    refute_received {:dispatch, _, _}
    assert Message.text(List.last(result.messages)) == "zero remains unavailable"
    assert Repo.get!(Run, f.run.id).provider_calls == 2
  end

  defp completed(text),
    do: [
      ReqLLM.StreamEvent.new(:text_delta, text),
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
        provider_meta: %{"status" => "completed"}
      })
    ]
end
