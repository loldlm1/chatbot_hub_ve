defmodule AgenticAssistantPlatformVe.RAG.Embeddings.HealthTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health

  test "runtime_summary/0 reports bumblebee semantic expectation safely" do
    original = Application.get_env(:agentic_assistant_platform_ve, :rag)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :rag, original)
    end)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :rag,
      Keyword.merge(original,
        embedding_provider: :bumblebee,
        embedding_dimensions: 384,
        bumblebee: [
          enabled: true,
          model_id: "sentence-transformers/all-MiniLM-L6-v2",
          serving_name: AgenticAssistantPlatformVe.RAG.Embeddings.Serving
        ]
      )
    )

    summary = Health.runtime_summary()

    assert summary.provider == :bumblebee
    assert summary.semantic_expected == true
    assert summary.model == "sentence-transformers/all-MiniLM-L6-v2"
    assert summary.serving_running == false
  end
end
