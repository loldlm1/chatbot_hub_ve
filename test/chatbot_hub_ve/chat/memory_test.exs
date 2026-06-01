defmodule ChatbotHubVe.Chat.MemoryTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.RAG.Citation
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.Repo

  test "moves old active intent into prior topics only from planner semantic memory" do
    memory = %SessionMemory{
      active_intent: "necesito arreglar una poceta con fuga",
      normalized_intent: "necesito arreglar una poceta con fuga",
      known_constraints: [%{"value" => "poceta"}],
      prior_topics: [],
      durable_facts: [],
      products_discussed: [],
      negative_catalog_findings: [],
      unresolved_questions: [],
      metadata: %{}
    }

    attrs =
      Memory.update_attrs(
        memory,
        %Message{content_redacted: "Ahora quiero piezas electricas", metadata: %{}},
        %Message{content_redacted: "Tenemos opciones electricas.", metadata: %{}},
        planner_memory_patch: %{"active_intent" => "piezas electricas"}
      )

    assert attrs.active_intent == "piezas electricas"

    assert [%{"intent" => "necesito arreglar una poceta con fuga", "relation" => "shifted"}] =
             attrs.prior_topics

    assert attrs.known_constraints == [%{"value" => "poceta"}]
  end

  test "does not fill semantic memory from deterministic user text without planner patch" do
    attrs =
      Memory.update_attrs(
        %SessionMemory{},
        %Message{content_redacted: "Ahora quiero piezas electricas", metadata: %{}},
        %Message{content_redacted: "Tenemos opciones electricas.", metadata: %{}}
      )

    assert attrs.active_intent == nil
    assert attrs.normalized_intent == nil
    assert attrs.known_constraints == []
  end

  test "persists the full bounded short-text contract" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    text = String.duplicate("a", SessionMemory.max_short_text())

    assert {:ok, memory} =
             %SessionMemory{}
             |> SessionMemory.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_session_id: session.id,
               normalized_intent: text,
               active_intent: text,
               unresolved_question: text
             })
             |> Repo.insert()

    assert memory.normalized_intent == text
    assert memory.active_intent == text
    assert memory.unresolved_question == text
  end

  test "anchors only selected products with catalog identity and moves stale anchors to prior context" do
    now = ~U[2026-05-19 12:00:00Z]
    memory = %SessionMemory{active_intent: "necesito fijar un cuadro", metadata: %{}}

    context =
      rag_context([
        %Citation{
          key: "P1",
          title: "Juego de dados 40 piezas",
          external_id: "prod_dados_40",
          sku: "SKU-DADOS-40",
          url: "https://store.example.com/products/dados"
        }
      ])

    attrs =
      Memory.update_attrs(
        memory,
        %Message{content_redacted: "Necesito fijar un cuadro en pared de bloque", metadata: %{}},
        %Message{
          content_redacted: "Usa el juego de dados 40 piezas.",
          metadata: %{
            "grounding" => %{
              "presentation" => %{"mode" => "recommended"},
              "citations" => [%{"title" => "Juego de dados 40 piezas"}]
            }
          }
        },
        grounding_context: context,
        now: now,
        planner_memory_patch: %{"active_intent" => "fijar cuadro pared bloque"}
      )

    assert [
             %{
               "title" => "Juego de dados 40 piezas",
               "external_id" => "prod_dados_40",
               "sku" => "SKU-DADOS-40"
             }
           ] = attrs.metadata["active_product_context"]

    assert attrs.metadata["prior_product_context"] == []

    prompt_text = Memory.prompt_text(struct(SessionMemory, attrs))
    assert prompt_text =~ "<active_products>"
    assert prompt_text =~ "<external_id>prod_dados_40</external_id>"

    shifted_attrs =
      Memory.update_attrs(
        struct(SessionMemory, attrs),
        %Message{content_redacted: "Ahora quiero piezas electricas", metadata: %{}},
        %Message{content_redacted: "Tenemos opciones electricas.", metadata: %{}},
        now: now,
        planner_memory_patch: %{"active_intent" => "piezas electricas"}
      )

    assert shifted_attrs.metadata["active_product_context"] == []

    assert [
             %{
               "title" => "Juego de dados 40 piezas",
               "external_id" => "prod_dados_40"
             }
           ] = shifted_attrs.metadata["prior_product_context"]
  end

  test "omits prior topics from prompt text when recent transcript is present" do
    memory = %SessionMemory{
      active_intent: "busco un regalo",
      prior_topics: [
        %{"intent" => "quiero una camisa formal", "relation" => "shifted"}
      ],
      durable_facts: [],
      known_constraints: [],
      products_discussed: [],
      negative_catalog_findings: [],
      unresolved_questions: [],
      metadata: %{}
    }

    with_prior_topics = Memory.prompt_text(memory, include_prior_topics: true)
    without_prior_topics = Memory.prompt_text(memory, include_prior_topics: false)

    assert with_prior_topics =~ "<memoria_de_la_conversacion>"
    assert with_prior_topics =~ "<prior_topics>"
    assert with_prior_topics =~ "<topic>quiero una camisa formal</topic>"
    assert with_prior_topics =~ "quiero una camisa formal"
    refute without_prior_topics =~ "<prior_topics>"
    refute without_prior_topics =~ "quiero una camisa formal"
    assert without_prior_topics =~ "<active_intent>busco un regalo</active_intent>"
    assert without_prior_topics =~ "busco un regalo"
  end

  test "budgeted prompt text preserves XML memory payload" do
    memory = %SessionMemory{
      active_intent: String.duplicate("busco un regalo formal ", 20),
      prior_topics: [
        %{"intent" => String.duplicate("camisa formal ", 20), "relation" => "shifted"}
      ],
      known_constraints: [
        %{"value" => String.duplicate("menos de cierto presupuesto ", 20)}
      ],
      products_discussed: [
        %{"title" => String.duplicate("Producto largo ", 20)}
      ],
      metadata: %{}
    }

    prompt_text = Memory.prompt_text(memory, character_budget: 360)

    assert prompt_text =~ "<memoria_de_la_conversacion>"
    assert prompt_text =~ "</memoria_de_la_conversacion>"

    [xml] =
      Regex.run(
        ~r/<memoria_de_la_conversacion>\s*(.*?)\s*<\/memoria_de_la_conversacion>/s,
        prompt_text,
        capture: :all_but_first
      )

    assert xml =~ "<semantic_memory>"
    assert xml =~ "<active_intent>busco un regalo formal"
    refute xml =~ "{"
    refute xml =~ "\"semantic_memory\""
  end

  test "does not anchor model-visible card titles without catalog identity" do
    attrs =
      Memory.update_attrs(
        %SessionMemory{},
        %Message{content_redacted: "Necesito una recomendacion", metadata: %{}},
        %Message{
          content_redacted: "Recomiendo Producto Inventado.",
          metadata: %{
            "grounding" => %{
              "presentation" => %{"mode" => "recommended"},
              "citations" => [%{"title" => "Producto Inventado"}]
            }
          }
        }
      )

    assert attrs.products_discussed == []
    assert attrs.metadata["active_product_context"] == []
    assert attrs.metadata["prior_product_context"] == []
  end

  defp rag_context(citations) do
    %RAGContext{
      query: :test_query,
      results: [],
      citations: citations,
      retrieval_mode: "vector",
      live_facts_status: "skipped"
    }
  end
end
