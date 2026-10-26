defmodule AgenticAssistantPlatformVe.RAG.Embeddings.ServingTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Serving

  test "native model and tokenizer repository pins revision and explicit cache/offline policy" do
    assert {:hf, "sentence-transformers/all-MiniLM-L6-v2", opts} =
             Serving.repository(cache_dir: "/tmp/owned-semantic-cache", offline: true)

    assert opts[:revision] == "1110a243fdf4706b3f48f1d95db1a4f5529b4d41"
    assert opts[:cache_dir] == "/tmp/owned-semantic-cache"
    assert opts[:offline] == true

    assert {:hf, "custom/model", [revision: "custom-revision"]} =
             Serving.repository(model_id: "custom/model", revision: "custom-revision")
  end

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
