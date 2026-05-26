defmodule ChatbotHubVe.Chat.MemoryPatchTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.MemoryPatch

  test "accepts allowlisted semantic fields and redacts sensitive text" do
    report =
      MemoryPatch.normalize(%{
        "active_intent" => "regalo practico para casa",
        "known_constraints" => ["economico", "mi correo es ana@example.com"],
        "preference_hints" => ["prefiere algo util"],
        "followup_reference" => "esas opciones de limpieza"
      })

    assert report.status == "accepted"
    assert report.patch["active_intent"] == "regalo practico para casa"
    assert "economico" in report.patch["known_constraints"]
    assert Enum.any?(report.patch["known_constraints"], &String.contains?(&1, "[EMAIL]"))
    assert report.patch["followup_reference"] == "esas opciones de limpieza"
  end

  test "rejects internal terms and evidence-owned fields" do
    report =
      MemoryPatch.normalize(%{
        "active_intent" => "usar catalog_evidence",
        "price" => "10",
        "stock" => "true",
        "known_constraints" => ["schema interno"]
      })

    assert report.status == "rejected"
    assert report.patch == nil
    assert "ignored_unknown_field:price" in report.diagnostics
    assert "ignored_unknown_field:stock" in report.diagnostics
  end

  test "converts accepted patch into bounded session memory attrs" do
    now = ~U[2026-05-26 12:00:00Z]

    attrs =
      %{
        "active_intent" => "regalo util para casa",
        "known_constraints" => ["disponible"],
        "unresolved_question" => "confirmar presupuesto",
        "conversation_goal" => "elegir una recomendacion"
      }
      |> MemoryPatch.semantic_attrs(now)

    assert attrs.active_intent == "regalo util para casa"
    assert attrs.normalized_intent == "regalo util para casa"

    assert [%{"value" => "disponible", "source" => "planner_memory_patch"}] =
             attrs.known_constraints

    assert [%{"question" => "confirmar presupuesto"}] = attrs.unresolved_questions
    assert attrs.metadata["conversation_goal"] == "elegir una recomendacion"
  end
end
