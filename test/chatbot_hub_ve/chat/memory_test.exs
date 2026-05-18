defmodule ChatbotHubVe.Chat.MemoryTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.SessionMemory

  test "moves old active intent into prior topics on a clear topic shift" do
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
        %Message{content_redacted: "Tenemos opciones electricas.", metadata: %{}}
      )

    assert attrs.active_intent == "ahora quiero piezas electricas"

    assert [%{"intent" => "necesito arreglar una poceta con fuga", "relation" => "shifted"}] =
             attrs.prior_topics

    assert attrs.known_constraints == []
  end
end
