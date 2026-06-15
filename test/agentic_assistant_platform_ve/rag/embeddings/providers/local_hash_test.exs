defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Providers.LocalHashTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.RAG.Embeddings

  test "local provider returns deterministic elixir-native vectors" do
    scope = scope_fixture()

    assert {:ok, first} = Embeddings.embed_texts(scope, ["Zapatos rojos deportivos"])
    assert {:ok, second} = Embeddings.embed_texts(scope, ["Zapatos rojos deportivos"])

    assert first.provider == "local"
    assert first.model == "local:hash-v1"
    assert first.dimensions == 384
    assert [vector] = first.vectors
    assert length(vector) == 384
    assert first.vectors == second.vectors
    assert first.metadata["elixir_native"] == true
  end
end
