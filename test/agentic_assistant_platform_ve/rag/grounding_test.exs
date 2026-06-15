defmodule AgenticAssistantPlatformVe.RAG.GroundingTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Traces

  test "build_grounding/4 stores a safe retrieval trace" do
    scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    session = chat_session_fixture(scope)
    product = ecommerce_product(external_id: "prod_red", name: "Zapatos rojos deportivos")

    assert {:ok, {:inserted, _document}} = Catalog.upsert_product(scope, setting, product)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Busco zapatos rojos")

    assert {:ok, context, trace} =
             RAG.build_grounding(scope, session, user_message, use_embeddings: false)

    assert context.trace_public_id == trace.public_id
    assert String.starts_with?(trace.public_id, "rag_trace_")
    assert trace.query_redacted == "Busco zapatos rojos"
    assert trace.retrieval_mode == "lexical"
    assert trace.result_count == 1
    assert [%{"citation_key" => "P1", "external_id" => "prod_red"}] = trace.items
    refute inspect(trace) =~ "aapv_int"

    assert [stored_trace] = Traces.list_for_session(scope, session)
    assert stored_trace.id == trace.id
  end
end
