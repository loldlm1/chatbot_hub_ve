defmodule AgenticAssistantPlatformVe.AgentRuntime.CatalogEvidenceTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AgentRuntime, Catalog, RAG}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, CatalogEvidence}

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(
        scope,
        setting,
        ecommerce_product(
          name: "Zapatos rojos",
          external_id: "shared-id",
          price_min: "0.00",
          price_max: "0.00",
          in_stock: false,
          purchasable: false
        ),
        enqueue_chunk_index?: false
      )

    session = chat_session_fixture(scope)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, scope.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, run.id)

    {:ok, context} =
      RAG.retrieve_products(scope, "zapatos rojos", use_chunks: true, use_embeddings: false)

    %{scope: scope, lease: lease, context: context, product: product}
  end

  test "run-held references preserve exact zero/false facts and survive reconstruction", f do
    assert {:ok, %{"products" => [product]}} = CatalogEvidence.capture(f.lease, f.context)
    assert product["price"] == "0.00"
    assert product["in_stock"] == false
    assert product["purchasable"] == false
    assert {:ok, _} = Ecto.UUID.cast(product["reference"])
    refute Map.has_key?(product, "tenant_id")
    assert {:ok, restored} = CatalogEvidence.context(f.lease)
    assert [citation] = restored.citations
    assert citation.key == product["reference"]
    assert citation.price == "0.00"
    assert citation.in_stock == false
  end

  test "references from another run never enter the current evidence context", f do
    {:ok, %{"products" => [product]}} = CatalogEvidence.capture(f.lease, f.context)
    other_scope = scope_fixture()
    session = chat_session_fixture(other_scope)

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, other_scope.tenant_id}, %{
        profile: "storefront",
        chat_session_id: session.id
      })

    {:ok, lease} = Admission.claim({:tenant, other_scope.tenant_id}, run.id)
    assert {:ok, context} = CatalogEvidence.context(lease)
    assert context.citations == []
    assert {:error, :evidence_scope_unavailable} = CatalogEvidence.capture(lease, f.context)
    refute Enum.any?(context.citations, &(&1.key == product["reference"]))
  end

  test "a fenced producer cannot persist late catalog evidence", f do
    assert {:ok, _} = AgentRuntime.finish(f.lease, "completed")
    assert {:error, :stale_execution} = CatalogEvidence.capture(f.lease, f.context)
    assert {:error, :stale_execution} = CatalogEvidence.context(f.lease)
  end

  test "a reference keeps its immutable facts when a later search changes the product", f do
    assert {:ok, %{"products" => [old]}} = CatalogEvidence.capture(f.lease, f.context)
    [citation] = f.context.citations
    changed = %{f.context | citations: [%{citation | price: "9.50", in_stock: true}]}
    assert {:ok, %{"products" => [new]}} = CatalogEvidence.capture(f.lease, changed)
    refute old["reference"] == new["reference"]
    assert {:ok, %{"products" => [same]}} = CatalogEvidence.capture(f.lease, changed)
    assert new == same
    assert {:ok, context} = CatalogEvidence.context(f.lease)
    by_reference = Map.new(context.citations, &{&1.key, &1})
    assert by_reference[old["reference"]].price == "0.00"
    assert by_reference[old["reference"]].in_stock == false
    assert by_reference[new["reference"]].price == "9.50"
    assert by_reference[new["reference"]].in_stock == true
  end

  test "revoked organization knowledge denies saved evidence at the next admission boundary", f do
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

    {:ok, session} =
      AgenticAssistantPlatformVe.Chat.start_session(scope, origin: "https://mall.example.com")

    {:ok, %{turn: turn}} =
      AgenticAssistantPlatformVe.Chat.start_runtime_turn(scope, session.public_id, "Zapatos",
        client_turn_id: "native-revocation-123"
      )

    run = Repo.get_by!(AgenticAssistantPlatformVe.AgentRuntime.Run, chat_turn_id: turn.id)
    {:ok, lease} = Admission.claim({:organization, organization.id}, run.id)
    {:ok, _} = AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.start(lease)

    {:ok, context} =
      RAG.retrieve_products(scope, "zapatos rojos", use_chunks: true, use_embeddings: false)

    assert {:ok, %{"products" => [_]}} = CatalogEvidence.capture(lease, context)

    {:ok, _} =
      AgenticAssistantPlatformVe.Assistants.remove_scope_tenant(knowledge, f.scope.tenant_id)

    assert {:error, :knowledge_scope_changed} = Admission.with_lease(lease, fn _, _ -> :ok end)
    assert {:error, :knowledge_scope_changed} = CatalogEvidence.context(lease)

    content =
      Jason.encode!(%{answer_text: "Old facts", card_mode: "none", selected_citation_keys: []})

    assert {:error, :knowledge_scope_changed} =
             AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.complete(lease, content)

    assert AgenticAssistantPlatformVe.Chat.list_recent_messages(scope, session)
           |> Enum.map(& &1.role) == ["user"]

    Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Run, run.id)
    |> Ecto.Changeset.change(lease_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    assert {:ok, _} = Admission.recover({:organization, organization.id}, run.id)

    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.RunWorker.perform(%Oban.Job{
               args: %{"run_id" => run.id}
             })

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Run, run.id).status == "unavailable"
    assert Repo.get!(AgenticAssistantPlatformVe.Chat.Turn, turn.id).status == "failed"
    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, :count) == 0
  end

  test "text scrubbing never corrupts exact financial facts", f do
    [citation] = f.context.citations

    context = %{
      f.context
      | citations: [%{citation | price: "123456789.00", title: "Contact shopper@example.com"}]
    }

    assert {:ok, %{"products" => [product]}} = CatalogEvidence.capture(f.lease, context)
    assert product["price"] == "123456789.00"
    assert product["title"] == "Contact [EMAIL]"
    assert {:ok, restored} = CatalogEvidence.context(f.lease)
    assert hd(restored.citations).key == product["reference"]
  end
end
