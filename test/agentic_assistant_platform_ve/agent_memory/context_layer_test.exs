defmodule AgenticAssistantPlatformVe.AgentMemory.ContextLayerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.ContextBudget
  alias AgenticAssistantPlatformVe.AgentMemory.ContextLayer
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  test "layers redact content and strip unsafe source metadata" do
    assert {:ok, layer} =
             ContextLayer.new(%{
               name: "peer_card",
               role: :system,
               content: "Prefiere ofertas. Correo ana@example.com token aapv_wgt_SECRET123",
               source_metadata: %{
                 "source" => "test",
                 "raw_prompt" => "private",
                 "authorization" => "Bearer abc123456",
                 "sequence" => 10
               }
             })

    assert layer.name == "peer_card"
    assert layer.role == "system"
    assert layer.content =~ "[EMAIL]"
    assert layer.content =~ "[TOKEN]"
    refute layer.content =~ "ana@example.com"
    refute layer.content =~ "aapv_wgt_SECRET123"
    assert layer.source_metadata == %{"source" => "test", "sequence" => 10}

    message = ContextLayer.to_message(layer)
    assert message.metadata["context_layer"] == "peer_card"
    assert message.metadata["context_layer_tokens"] == layer.token_estimate
  end

  test "renders XML-safe prompt sections" do
    layer =
      ContextLayer.xml!(
        %{name: "current_state"},
        "agent_memory_current_state",
        %{"content" => "Necesita <poceta> & silicon"}
      )

    assert layer.content =~ "<agent_memory_current_state>"
    assert layer.content =~ "Necesita &lt;poceta&gt; &amp; silicon"
    refute layer.content =~ "<poceta>"
  end

  test "selects required and priority layers while recording omissions" do
    budget =
      ContextBudget.new(:planner, PromptBudget.new(target_input_tokens: 80),
        max_context_tokens: 30
      )

    required =
      ContextLayer.new!(%{
        name: "summary",
        content: "Resumen corto",
        required?: true,
        priority: 1,
        token_estimate: 10
      })

    selected =
      ContextLayer.new!(%{
        name: "commitments",
        content: "El asistente prometio comparar la lista anterior",
        priority: 2,
        token_estimate: 15
      })

    omitted =
      ContextLayer.new!(%{
        name: "recent_transcript",
        role: "user",
        content: "Mensaje largo que no cabe en el presupuesto disponible",
        priority: 90,
        token_estimate: 20
      })

    result = ContextBudget.select([omitted, selected, required], budget)

    assert Enum.map(result.selected_layers, & &1.name) == ["summary", "commitments"]

    assert [%{"name" => "recent_transcript", "reason" => "token_budget_exceeded"}] =
             result.omitted_layers

    assert result.used_tokens == 25
    assert result.budget["phase"] == "planner"
  end
end
