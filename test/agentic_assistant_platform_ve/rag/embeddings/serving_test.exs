defmodule AgenticAssistantPlatformVe.RAG.Embeddings.ServingTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Serving

  test "children/1 keeps the app bootable when bumblebee model loading fails" do
    rag_config = [
      embedding_provider: :bumblebee,
      bumblebee: [
        enabled: true,
        serving_builder: fn _opts ->
          {:error,
           "failed to make an HTTP request, reason: {:failed_connect, [{:to_address, {'huggingface.co', 443}}, {:inet, [:inet], :nxdomain}]}"}
        end
      ]
    ]

    log =
      capture_log(fn ->
        assert Serving.children(rag_config) == []
      end)

    assert log =~ "Bumblebee embedding serving unavailable during boot"
    assert log =~ "semantic RAG remains blocked until model loading succeeds"
    assert log =~ "huggingface.co"
  end

  test "children/1 stays disabled when semantic bumblebee serving is not expected" do
    assert Serving.children(embedding_provider: :local, bumblebee: [enabled: true]) == []
    assert Serving.children(embedding_provider: :bumblebee, bumblebee: [enabled: false]) == []
  end
end
