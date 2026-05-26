defmodule ChatbotHubVe.Chat.MemoryCoordinatorTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.MemoryCoordinator

  test "applies planner semantic memory patch without deterministic fallback" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Busco algo util para la casa")

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(scope, session, "Puedo buscar opciones utiles.")

    assert [] =
             MemoryCoordinator.maybe_update(
               scope,
               session,
               user_message,
               assistant_message,
               {nil,
                [
                  planner_memory_patch: %{
                    "active_intent" => "regalo util para casa",
                    "known_constraints" => ["util"],
                    "conversation_goal" => "elegir una recomendacion practica"
                  },
                  planner_memory_patch_status: "accepted"
                ]}
             )

    memory = Chat.get_session_memory(scope, session)
    assert memory.active_intent == "regalo util para casa"

    assert [%{"value" => "util", "source" => "planner_memory_patch"}] =
             memory.known_constraints

    assert memory.metadata["semantic_memory"]["conversation_goal"] ==
             "elegir una recomendacion practica"
  end

  test "keeps semantic memory blank when no planner patch is supplied" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Busco algo util para la casa")

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(scope, session, "Puedo buscar opciones utiles.")

    assert [] =
             MemoryCoordinator.maybe_update(scope, session, user_message, assistant_message, nil)

    memory = Chat.get_session_memory(scope, session)
    assert memory.active_intent == nil
    assert memory.normalized_intent == nil
    assert memory.known_constraints == []
  end
end
