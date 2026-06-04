defmodule ChatbotHubVe.Chat.MemoryPatchTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.MemoryPatch

  test "normalizes legacy semantic fields for audit and redacts sensitive text" do
    report =
      MemoryPatch.normalize(%{
        "active_intent" => "regalo practico para casa",
        "known_constraints" => ["economico", "mi correo es ana@example.com"],
        "preference_hints" => ["prefiere algo util"],
        "followup_reference" => "esas opciones de limpieza"
      })

    assert report.status == "ignored_legacy"
    assert report.patch == nil
    assert report.legacy_patch["active_intent"] == "regalo practico para casa"
    assert "economico" in report.legacy_patch["known_constraints"]
    assert Enum.any?(report.legacy_patch["known_constraints"], &String.contains?(&1, "[EMAIL]"))
    assert report.legacy_patch["followup_reference"] == "esas opciones de limpieza"
    assert "planner_memory_patch_deprecated" in report.diagnostics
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

  test "does not convert legacy patch into session memory attrs" do
    now = ~U[2026-05-26 12:00:00Z]

    attrs =
      %{
        "active_intent" => "regalo util para casa",
        "known_constraints" => ["disponible"],
        "unresolved_question" => "confirmar presupuesto",
        "conversation_goal" => "elegir una recomendacion"
      }
      |> MemoryPatch.semantic_attrs(now)

    assert attrs == %{}
  end
end
