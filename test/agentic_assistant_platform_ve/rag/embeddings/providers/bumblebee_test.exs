defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Providers.BumblebeeTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.RAG.Embeddings

  test "uses configured bumblebee model id when no model override is provided" do
    scope = scope_fixture()
    previous_rag_config = Application.get_env(:agentic_assistant_platform_ve, :rag)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :rag, previous_rag_config)
    end)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      previous_rag_config
      |> Keyword.put(:embedding_provider, :bumblebee)
      |> Keyword.put(:embedding_model, "local:hash-v1")
      |> Keyword.put(
        :bumblebee,
        previous_rag_config
        |> Keyword.get(:bumblebee, [])
        |> Keyword.put(:model_id, "sentence-transformers/test-model")
      )
    )

    serving = fn _texts -> [%{embedding: Nx.tensor([1, 2, 3])}] end

    assert Embeddings.embedding_model() == "sentence-transformers/test-model"

    assert {:ok, response} =
             Embeddings.embed_texts(scope, ["zapatos rojos"],
               serving: serving,
               dimensions: 3
             )

    assert response.provider == "bumblebee"
    assert response.model == "sentence-transformers/test-model"
  end

  test "embed_texts/3 uses an injected serving and returns float vectors" do
    scope = scope_fixture()

    serving = fn texts ->
      Enum.map(texts, fn _text -> %{embedding: Nx.tensor([1, 2, 3])} end)
    end

    assert {:ok, response} =
             Embeddings.embed_texts(scope, ["zapatos rojos", "camisa negra"],
               provider: :bumblebee,
               serving: serving,
               model: "test:model",
               dimensions: 3
             )

    assert response.provider == "bumblebee"
    assert response.model == "test:model"
    assert response.dimensions == 3
    assert response.vectors == [[1.0, 2.0, 3.0], [1.0, 2.0, 3.0]]
  end

  test "embed_texts/3 rejects invalid vector shapes" do
    scope = scope_fixture()
    serving = fn _texts -> [%{embedding: Nx.tensor([1, 2])}] end

    assert {:error, error} =
             Embeddings.embed_texts(scope, ["zapatos rojos"],
               provider: :bumblebee,
               serving: serving,
               model: "test:model",
               dimensions: 3
             )

    assert error.type == :invalid_response
  end

  test "embed_texts/3 maps slow serving calls to timeout errors" do
    scope = scope_fixture()

    serving = fn _texts ->
      Process.sleep(50)
      [%{embedding: Nx.tensor([1, 2, 3])}]
    end

    assert {:error, error} =
             Embeddings.embed_texts(scope, ["zapatos rojos"],
               provider: :bumblebee,
               serving: serving,
               model: "test:model",
               dimensions: 3,
               timeout: 1
             )

    assert error.type == :timeout
  end
end
