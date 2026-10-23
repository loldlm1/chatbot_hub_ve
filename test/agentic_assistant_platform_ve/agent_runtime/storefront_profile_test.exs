defmodule AgenticAssistantPlatformVe.AgentRuntime.StorefrontProfileTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AgentRuntime, Catalog}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, ToolPolicy}
  alias AgenticAssistantPlatformVe.AgentRuntime.Tools.CatalogSearch
  import Mox
  alias BeamWeaver.Core.Message

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)

    stub(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
      {:error, :unavailable}
    end)

    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    {:ok, {:inserted, _}} =
      Catalog.upsert_product(
        scope,
        setting,
        ecommerce_product(name: "Zapatos rojos", in_stock: false),
        enqueue_chunk_index?: false
      )

    session = chat_session_fixture(scope)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, scope.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, run.id)
    %{lease: lease, run: run, scope: scope, setting: setting}
  end

  test "native profile offers only the scoped read-only catalog tool", f do
    assert {:ok, agent} =
             AgenticAssistantPlatformVe.AgentRuntime.Profiles.Storefront.build(f.lease)

    assert agent

    assert {:error, :admin_unavailable} =
             AgenticAssistantPlatformVe.AgentRuntime.Profiles.Admin.build(f.lease)
  end

  test "tool arguments cannot select another scope or provide credentials", f do
    assert {:ok, %{"products" => [product]}} =
             CatalogSearch.invoke(
               nil,
               %{"query" => "zapatos rojos", context: %{lease: f.lease}},
               []
             )

    assert product["in_stock"] == false
    refute Map.has_key?(product, "tenant_id")
    assert [trace] = Repo.all(AgenticAssistantPlatformVe.RAG.RetrievalTrace)
    assert trace.agent_run_id == f.run.id
    assert trace.tenant_id == f.scope.tenant_id
    assert trace.retrieval_mode in ["chunks", "lexical", "hybrid"]
    assert [event] = Repo.all(AgenticAssistantPlatformVe.Usage.Event)
    assert event.retrieval_count == 1 and event.reference_public_id == trace.public_id

    assert {:error, :invalid_catalog_query} =
             CatalogSearch.invoke(
               nil,
               %{"query" => "zapatos rojos", "tenant_id" => 999, context: %{lease: f.lease}},
               []
             )

    assert {:error, :invalid_catalog_query} =
             CatalogSearch.invoke(
               nil,
               %{
                 "query" => "zapatos rojos",
                 "credential" => "PRIVATE",
                 context: %{lease: f.lease}
               },
               []
             )
  end

  test "native catalog snapshots retain fresh exact live facts", f do
    {:ok, _} =
      AgenticAssistantPlatformVe.Ecommerce.update_connection_setting(f.scope, f.setting, %{
        raw_credential: "synthetic-runtime-catalog-token"
      })

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn connection,
                                                                              [
                                                                                %{
                                                                                  external_id:
                                                                                    external_id
                                                                                }
                                                                              ],
                                                                              _ ->
      assert connection.token == "synthetic-runtime-catalog-token"

      {:ok,
       [
         %AgenticAssistantPlatformVe.Ecommerce.LiveFact{
           external_id: external_id,
           updated_at: ~U[2026-10-23 00:00:00Z],
           price: nil,
           in_stock: false,
           available: false,
           purchasable: false
         }
       ]}
    end)

    assert {:ok, %{"products" => [product]}} =
             CatalogSearch.invoke(
               nil,
               %{"query" => "zapatos rojos", context: %{lease: f.lease}},
               []
             )

    assert product["price"] == nil
    assert product["in_stock"] == false

    assert {:ok, evidence} =
             AgenticAssistantPlatformVe.AgentRuntime.CatalogEvidence.context(f.lease)

    assert evidence.live_facts_status == "succeeded"
    assert hd(evidence.citations).facts_source == "live_facts"
    verify!()
  end

  test "tool budgets include model-requested calls that fail validation", f do
    state = %{
      messages: [
        Message.assistant("",
          tool_calls: Enum.map(1..8, &%{id: "bad-#{&1}", name: "unknown", args: %{}})
        )
      ]
    }

    assert nil ==
             ToolPolicy.after_model(nil, state, %{
               context: %{lease: f.lease},
               task_id: "after-model-1",
               step: 1
             })

    assert Repo.get!(Run, f.run.id).tool_calls == 8

    state = %{
      messages: [
        Message.assistant("",
          tool_calls: [%{id: "ninth", name: "catalog_search", args: %{"query" => "zapatos"}}]
        )
      ]
    }

    assert {:error, :tool_budget_exhausted} =
             ToolPolicy.after_model(nil, state, %{
               context: %{lease: f.lease},
               task_id: "after-model-2",
               step: 2
             })

    assert Repo.get!(Run, f.run.id).tool_calls == 8
  end

  test "replaying a charged native middleware task after worker loss spends no extra budget", f do
    state = %{
      messages: [
        Message.assistant("",
          tool_calls: [
            %{id: "same-call-id", name: "catalog_search", args: %{"query" => "zapatos"}}
          ]
        )
      ]
    }

    runtime = %{context: %{lease: f.lease}, task_id: "stable-native-task", step: 3}
    assert nil == ToolPolicy.after_model(nil, state, runtime)
    assert Repo.get!(Run, f.run.id).tool_calls == 1
    # Simulate loss after charge commit but before BeamWeaver checkpoint write.
    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(lease_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    assert {:ok, _} = Admission.recover({:tenant, f.run.tenant_id}, f.run.id)
    assert {:ok, next} = Admission.claim({:tenant, f.run.tenant_id}, f.run.id)
    assert nil == ToolPolicy.after_model(nil, state, %{runtime | context: %{lease: next}})
    assert Repo.get!(Run, f.run.id).tool_calls == 1
    # A new model response with the same provider call ID is a new charge.
    assert nil ==
             ToolPolicy.after_model(nil, state, %{
               runtime
               | context: %{lease: next},
                 task_id: "next-native-task",
                 step: 4
             })

    assert Repo.get!(Run, f.run.id).tool_calls == 2
    assert {:error, :profile_unavailable} = ToolPolicy.after_model(nil, state, runtime)
  end

  test "an obsolete profile cannot restore tool authority", f do
    Repo.get!(Run, f.run.id) |> Ecto.Changeset.change(profile_version: 2) |> Repo.update!()

    assert {:error, :profile_unavailable} =
             CatalogSearch.invoke(
               nil,
               %{"query" => "zapatos rojos", context: %{lease: f.lease}},
               []
             )
  end
end
