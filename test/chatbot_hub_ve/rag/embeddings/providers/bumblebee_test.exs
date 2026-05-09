defmodule ChatbotHubVe.RAG.Embeddings.Providers.BumblebeeTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.RAG.Embeddings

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
