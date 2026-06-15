defmodule AgenticAssistantPlatformVe.LLM.ToolLoopAuditsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudit
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits

  test "captures sanitized native tool-loop summary and conclusion" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Necesito un martillo")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 4,
        metadata: %{"workflow_phase" => "tool_orchestrator"}
      })

    assert {:ok, %ToolLoopAudit{} = audit} =
             ToolLoopAudits.capture_conclusion(scope, attempt, %{
               native_tool_round: 1,
               tool_chain_summary: %{
                 "evidence_status" => "sufficient",
                 "tools_called" => ["search_catalog"],
                 "queries" => ["martillo reforzado ana@example.com"],
                 "products" => [
                   %{
                     "external_id" => "spree_product_1779764032",
                     "title" => "Martillo 1234567890"
                   }
                 ]
               },
               tool_loop_conclusion:
                 "Evidencia lista para recomendar. Contacto visto: ana@example.com"
             })

    assert audit.tenant_id == scope.tenant_id
    assert audit.workflow_phase == "native_tool_loop"
    assert audit.native_tool_round == 1

    assert [row] = ToolLoopAudits.list_for_attempts(scope, [attempt.id])
    assert row.evidence_status == "sufficient"
    assert row.tool_names == ["search_catalog"]
    assert row.summary_redacted["queries"] == ["martillo reforzado [EMAIL]"]

    assert row.summary_redacted["products"] == [
             %{
               "external_id" => "spree_product_1779764032",
               "title" => "Martillo 1234567890"
             }
           ]

    assert row.conclusion_redacted == "Evidencia lista para recomendar. Contacto visto: [EMAIL]"
    assert is_binary(row.conclusion_sha256)
    assert row.expires_at
    assert ToolLoopAudits.list_for_attempts(other_scope, [attempt.id]) == []
  end

  test "prunes expired native tool-loop audits" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Necesito un martillo")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 4,
        metadata: %{"workflow_phase" => "tool_orchestrator"}
      })

    {:ok, audit} =
      ToolLoopAudits.capture_conclusion(scope, attempt, %{
        native_tool_round: 1,
        tool_chain_summary: %{"evidence_status" => "sufficient"},
        tool_loop_conclusion: "Evidencia lista."
      })

    audit
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :day))
    |> Repo.update!()

    assert {:ok, 1} = ToolLoopAudits.prune_expired()
    assert ToolLoopAudits.list_for_attempts(scope, [attempt.id]) == []
  end
end
