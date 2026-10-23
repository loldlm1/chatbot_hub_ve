defmodule AgenticAssistantPlatformVe.AgentRuntime.FinalAnswerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.FinalAnswer
  alias AgenticAssistantPlatformVe.RAG.{Citation, Context, Query}

  setup do
    {:ok, query} = Query.new(scope_fixture(), "zapatos")

    a = %Citation{
      key: Ecto.UUID.generate(),
      title: "Store A",
      external_id: "shared",
      sku: "shared",
      source_store_id: "same-store-id",
      price: "0.00",
      currency: "USD",
      in_stock: false
    }

    b = %Citation{
      key: Ecto.UUID.generate(),
      title: "Store B",
      external_id: "shared",
      sku: "shared",
      source_store_id: "same-store-id",
      price: "12.00",
      currency: "USD",
      in_stock: true
    }

    context = %Context{
      query: query,
      results: [],
      citations: [a, b],
      retrieval_mode: "lexical",
      live_facts_status: "skipped"
    }

    %{a: a, b: b, context: context}
  end

  test "run reference order preserves distinct stores with identical commerce identities", f do
    answer =
      Jason.encode!(%{
        "answer_text" => "Estas son dos opciones.",
        "card_mode" => "related",
        "selected_citation_keys" => [f.b.key, f.a.key]
      })

    assert {:ok, result} = FinalAnswer.validate(answer, f.context)
    assert result.content == "Estas son dos opciones."
    assert Enum.map(result.grounding["citations"], & &1["title"]) == ["Store B", "Store A"]
    assert Enum.at(result.grounding["citations"], 1)["price"] == "0.00"
    assert Enum.at(result.grounding["citations"], 1)["in_stock"] == false
    refute inspect(result.grounding) =~ f.a.key
    refute inspect(result.grounding) =~ "shared"
  end

  test "unknown references, external identities and model-supplied card fields are rejected", f do
    for envelope <- [
          %{
            "answer_text" => "Una opcion.",
            "card_mode" => "recommended",
            "selected_citation_keys" => [Ecto.UUID.generate()]
          },
          %{
            "answer_text" => "Una opcion.",
            "card_mode" => "recommended",
            "selected_citation_keys" => [f.a.key, f.a.key]
          },
          %{
            "answer_text" => "Una opcion.",
            "card_mode" => "none",
            "selected_citation_keys" => [f.a.key]
          },
          %{
            "answer_text" => "Una opcion.",
            "card_mode" => "recommended",
            "selected_products" => [%{"external_id" => "shared"}]
          },
          %{
            "answer_text" => "Una opcion.",
            "card_mode" => "recommended",
            "selected_citation_keys" => [f.a.key],
            "price" => "1.00"
          }
        ] do
      assert {:error, :invalid_answer} = FinalAnswer.validate(Jason.encode!(envelope), f.context)
    end
  end

  test "unsupported availability and invented price cannot become grounded answers", f do
    for text <- ["Disponible en stock.", "Su precio es USD 500."] do
      answer =
        Jason.encode!(%{
          "answer_text" => text,
          "card_mode" => "recommended",
          "selected_citation_keys" => [f.a.key]
        })

      assert {:error, :invalid_answer} = FinalAnswer.validate(answer, f.context)
    end
  end
end
