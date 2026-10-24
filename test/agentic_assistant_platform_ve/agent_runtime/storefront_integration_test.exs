defmodule AgenticAssistantPlatformVe.AgentRuntime.StorefrontIntegrationTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Mox
  alias AgenticAssistantPlatformVe.{Accounts, Chat, Catalog}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Runner, TurnExecution}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    Dispatch,
    ProfileProof,
    ProviderConnection,
    Router,
    Settlement,
    Allowances,
    Reservation
  }

  alias AgenticAssistantPlatformVe.Chat.{Message, Turn, TurnEvents}

  defmodule Client do
    def stream(_, _, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)

      {:ok, _} =
        Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic native storefront request")

      content =
        Jason.encode!(%{
          answer_text: "Hola, puedo ayudarte.",
          card_mode: "none",
          selected_citation_keys: []
        })

      events = [
        ReqLLM.StreamEvent.new(:text_delta, content),
        ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
          provider_meta: %{"status" => "completed"}
        })
      ]

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  defmodule CatalogClient do
    def stream(_, context, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)

      {:ok, _} =
        Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic native catalog request")

      events =
        case Enum.find(context.messages, &(&1.role == :tool)) do
          nil ->
            [
              ReqLLM.StreamEvent.new(:tool_call, %{
                id: "read-shoes",
                name: "catalog_search",
                arguments: %{"query" => "zapatos rojos"}
              }),
              ReqLLM.StreamEvent.new(:finish, %{finish_reason: :tool_calls}, %{
                provider_meta: %{"status" => "completed"}
              })
            ]

          tool ->
            content = Enum.map_join(tool.content, &(&1.text || ""))

            %{"products" => [%{"reference" => reference, "price" => "0.00", "in_stock" => false}]} =
              Jason.decode!(content)

            answer =
              Jason.encode!(%{
                answer_text: "Encontre esta opcion.",
                card_mode: "related",
                selected_citation_keys: [reference]
              })

            [
              ReqLLM.StreamEvent.new(:text_delta, answer),
              ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
                provider_meta: %{"status" => "completed"}
              })
            ]
        end

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  defmodule OrgClient do
    def stream(%{auth: {:api_key, "PRIVATE-SYNTHETIC-ORG-ONLY"}} = model, context, opts),
      do: CatalogClient.stream(model, context, opts)
  end

  defmodule Executor do
    def run(lease), do: Runner.run(lease, client: Client)
  end

  defmodule FallbackBlockingClient do
    def stream(_, _, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)

      {:ok, _} =
        Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic cancellation request")

      events =
        if permit.provider == :openai do
          [ReqLLM.StreamEvent.new(:error, %{status: 429})]
        else
          Stream.resource(
            fn -> :waiting end,
            fn
              :waiting ->
                send(
                  Process.whereis(:native_storefront_cancel_test),
                  {:fallback_started, self(), permit.id}
                )

                receive do
                  :release ->
                    answer =
                      Jason.encode!(%{
                        answer_text: "Late answer",
                        card_mode: "none",
                        selected_citation_keys: []
                      })

                    {[
                       ReqLLM.StreamEvent.new(:text_delta, answer),
                       ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
                         provider_meta: %{"status" => "completed"}
                       })
                     ], :done}
                after
                  2_000 -> {:halt, :done}
                end

              :done ->
                {:halt, :done}
            end,
            fn _ -> :ok end
          )
        end

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  defmodule CancellationExecutor do
    def run(lease), do: Runner.run(lease, client: FallbackBlockingClient)
  end

  setup do
    AgenticAssistantPlatformVe.AgentRuntime.ClusterCase.preload_release_modules()
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()
    owner = {:tenant, scope.tenant_id}
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Hola",
        client_turn_id: "native-runner-123",
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)
    {:ok, lease} = Admission.claim(owner, run.id)

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    {:ok, public} = Connections.put_api_key(ref, owner, :openai, "PRIVATE-SYNTHETIC-STORE-ONLY")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/model", "reasoning" => "low", "context_window" => 32_768}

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

    %{scope: scope, lease: lease, run: run, turn: turn, session: session, owner: owner}
  end

  test "native stream publishes only safe public events and atomically completes", f do
    :ok = TurnEvents.subscribe(f.turn)
    assert {:ok, "completed"} = Runner.run(f.lease, client: Client)
    turn = Repo.get!(Turn, f.turn.id) |> Repo.preload(:assistant_message)
    assert turn.status == "completed"
    assert turn.assistant_message.content_redacted == "Hola, puedo ayudarte."
    assert Repo.get!(Run, f.run.id).status == "completed"
    assert Repo.aggregate(Dispatch, :count) == 1
    assert_received {:chat_turn_event, _, _, %{type: :started}}
    assert_received {:chat_turn_event, _, _, %{type: :completed}}
    refute_received {:chat_turn_event, _, _, %{type: :delta}}
    assert Repo.aggregate(Message, :count) == 2
  end

  test "native model-tool-model preserves fresh catalog facts and safe cards", f do
    setting = connection_setting_fixture(f.scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(
        f.scope,
        setting,
        ecommerce_product(name: "Zapatos rojos", in_stock: true),
        enqueue_chunk_index?: false
      )

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
      {:ok,
       [
         %AgenticAssistantPlatformVe.Ecommerce.LiveFact{
           external_id: product.external_id,
           updated_at: ~U[2026-10-23 00:00:00Z],
           price: "0.00",
           currency: "USD",
           in_stock: false,
           available: false,
           purchasable: false
         }
       ]}
    end)

    :ok = TurnEvents.subscribe(f.turn)
    assert {:ok, "completed"} = Runner.run(f.lease, client: CatalogClient)
    assert Repo.aggregate(Dispatch, :count) == 2
    assert Repo.get!(Run, f.run.id).tool_calls == 1
    assert_received {:chat_turn_event, _, _, %{type: :tool_call_delta}}
    turn = Repo.get!(Turn, f.turn.id) |> Repo.preload(:assistant_message)
    assert turn.status == "completed"
    grounding = turn.assistant_message.metadata["grounding"]
    assert grounding["live_facts_status"] == "succeeded"
    assert [%{"price" => "0.00", "in_stock" => false}] = grounding["citations"]
    refute inspect(grounding) =~ "PRIVATE"
    verify!()
  end

  test "removed organization knowledge prevents checkpoint recovery from sending or publishing saved facts",
       f do
    setting = connection_setting_fixture(f.scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(f.scope, setting, ecommerce_product(name: "Zapatos rojos"),
        enqueue_chunk_index?: false
      )

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
      {:ok,
       [
         %AgenticAssistantPlatformVe.Ecommerce.LiveFact{
           external_id: product.external_id,
           updated_at: ~U[2026-10-23 00:00:00Z],
           price: "0.00",
           in_stock: false
         }
       ]}
    end)

    organization = organization_fixture()

    organization_tenant_fixture(
      organization,
      AgenticAssistantPlatformVe.Tenants.get_tenant!(f.scope.tenant_id)
    )

    {:ok, assistant} =
      AgenticAssistantPlatformVe.Assistants.ensure_default_organization_assistant(organization)

    knowledge = AgenticAssistantPlatformVe.Assistants.get_default_knowledge_scope(assistant)

    {:ok, _} =
      AgenticAssistantPlatformVe.Assistants.add_scope_tenant(knowledge, f.scope.tenant_id)

    {:ok, scope} =
      AgenticAssistantPlatformVe.Assistants.RuntimeScope.from_organization_assistant(assistant)

    {:ok, session} = Chat.start_session(scope, origin: "https://mall.example.com")

    {:ok, %{turn: turn}} =
      Chat.start_runtime_turn(scope, session.public_id, "Zapatos rojos",
        client_turn_id: "native-org-checkpoint-123"
      )

    owner = {:organization, organization.id}

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    {:ok, public} = Connections.put_api_key(ref, owner, :openai, "PRIVATE-SYNTHETIC-ORG-ONLY")
    connection = Repo.get!(ProviderConnection, public.id)

    selection = %{
      "model" => "synthetic/org-model",
      "reasoning" => "low",
      "context_window" => 32_768
    }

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

    run = Repo.get_by!(Run, chat_turn_id: turn.id)
    {:ok, lease} = Admission.claim(owner, run.id)
    {:ok, _} = TurnExecution.start(lease)

    {:ok, agent} =
      AgenticAssistantPlatformVe.AgentRuntime.Profiles.Storefront.build(lease, client: OrgClient)

    config = %{"configurable" => %{"thread_id" => run.id}}

    assert {:ok, _} =
             BeamWeaver.Agent.invoke(
               agent,
               %{messages: [BeamWeaver.Core.Message.user("Zapatos rojos")]},
               config: config,
               context: %{lease: lease},
               model_opts: [stream: true, trace?: false],
               trace?: false
             )

    assert Repo.aggregate(Dispatch, :count) == 2

    {:ok, _} =
      AgenticAssistantPlatformVe.Assistants.remove_scope_tenant(knowledge, f.scope.tenant_id)

    Repo.get!(Run, run.id)
    |> Ecto.Changeset.change(lease_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    assert {:ok, _} = Admission.recover(owner, run.id)

    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
               args: %{"run_id" => run.id}
             })

    assert Repo.get!(Run, run.id).status == "unavailable"
    assert Repo.get!(Turn, turn.id).status == "failed"
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
    assert Repo.aggregate(Dispatch, :count) == 2
    verify!()
  end

  test "compatibility message stream uses the same durable native root and ignores old routing attrs",
       f do
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      executor: Executor
    )

    session = chat_session_fixture(f.scope)

    assert {:ok, %{stream: stream, user_message: user}} =
             Chat.respond_to_user_message_stream(f.scope, session, "Hola",
               llm_opts: [provider: :fake, api_key: "UNTRUSTED-BROWSER-KEY"],
               workflow_contract: "legacy_direct"
             )

    run = Repo.get_by!(Run, chat_session_id: session.id)
    assert run.chat_turn_id

    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
               args: %{"run_id" => run.id}
             })

    events = Enum.to_list(stream)
    assert Enum.map(events, & &1.type) == [:started, :delta, :completed]

    assert List.last(events).metadata["assistant_message"].content_redacted ==
             "Hola, puedo ayudarte."

    assert List.last(events).metadata["turn"].user_message_id == user.id
    assert Repo.aggregate(Dispatch, :count) == 1
    refute inspect(events) =~ "UNTRUSTED-BROWSER-KEY"
  end

  test "cancellation during actual fallback streaming keeps its unknown financial liability", f do
    Process.register(self(), :native_storefront_cancel_test)

    previous_prices =
      Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    on_exit(fn ->
      Application.put_env(
        :agentic_assistant_platform_ve,
        :qualified_openrouter_pricing,
        previous_prices
      )
    end)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "1",
        completion_usd_per_million: "1",
        request_usd: "0",
        max_input_tokens: 16_000,
        max_tokens: 2_000,
        charged_output_bound: 2_000,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
      enabled: true,
      executor: CancellationExecutor
    )

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    {:ok, public} =
      Connections.put_api_key(ref, f.owner, :openrouter, "PRIVATE-SYNTHETIC-FALLBACK")

    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/model", "reasoning" => "low", "context_window" => 32_768}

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

    {:ok, _} = Allowances.configure(ref, f.owner, true)
    session = chat_session_fixture(f.scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(f.scope, session.public_id, "Hola",
        client_turn_id: "native-cancel-inference-123"
      )

    run = Repo.get_by!(Run, chat_turn_id: turn.id)

    worker =
      Task.async(fn ->
        AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
          args: %{"run_id" => run.id}
        })
      end)

    assert_receive {:fallback_started, producer, dispatch_id}, 2_000
    before = Repo.get_by!(Reservation, dispatch_id: dispatch_id)
    assert before.reserved_micros > 0

    assert {:ok, %{status: "cancelled"}} =
             Chat.cancel_widget_turn(f.scope, session.public_id, turn.public_id)

    send(producer, :release)
    assert :ok = Task.await(worker, 3_000)
    assert Repo.get!(Run, run.id).status == "cancelled"
    assert Repo.get!(Turn, turn.id).status == "cancelled"
    after_cancel = Repo.get_by!(Reservation, dispatch_id: dispatch_id)
    assert after_cancel.reserved_micros == before.reserved_micros
    refute after_cancel.status == "settled"
    assert Enum.map(Chat.list_recent_messages(f.scope, session), & &1.role) == ["user"]
    assert Repo.aggregate(Dispatch, :count) == 2
  end

  test "recovery after final graph checkpoint publishes once without another provider call", f do
    {:ok, _} = TurnExecution.start(f.lease)

    {:ok, agent} =
      AgenticAssistantPlatformVe.AgentRuntime.Profiles.Storefront.build(f.lease, client: Client)

    config = %{"configurable" => %{"thread_id" => f.run.id}}

    assert {:ok, _} =
             BeamWeaver.Agent.invoke(agent, %{messages: [BeamWeaver.Core.Message.user("Hola")]},
               config: config,
               context: %{lease: f.lease},
               model_opts: [stream: true, trace?: false],
               trace?: false
             )

    assert Repo.get!(Turn, f.turn.id).status == "running"
    assert Repo.aggregate(Message, :count) == 1

    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(lease_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    {:ok, _} = Admission.recover(f.owner, f.run.id)
    {:ok, next} = Admission.claim(f.owner, f.run.id)
    assert {:ok, "completed"} = Runner.run(next, client: Client)
    assert Repo.aggregate(Dispatch, :count) == 1
    assert Repo.aggregate(Message, :count) == 2
    assert Repo.get!(Turn, f.turn.id).status == "completed"
  end
end
