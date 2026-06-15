defmodule AgenticAssistantPlatformVe.AdminOperations.PromptPreviewTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.PromptEvidence
  alias AgenticAssistantPlatformVe.AdminOperations.PromptPreview
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry

  test "reveals deterministic exact prompt when registry version and hash match" do
    text = PromptBuilder.system_prompt()
    evidence = evidence_for("final_answer", "final_answer_contract", sha256(text))

    assert {:ok, preview} = PromptPreview.reveal(evidence, 1, 1)

    assert preview.state == :deterministic_exact
    assert preview[:exact?]
    assert preview[:content_sha256_matches?]
    assert preview[:layer_version_matches?]
    assert preview.content =~ "<rol_asistente>"
  end

  test "labels deterministic reveal as current registry when historical version cannot be proven" do
    text = PromptBuilder.system_prompt()

    evidence =
      evidence_for("final_answer", "final_answer_contract", sha256(text),
        layer_version: "old_registry_version"
      )

    assert {:ok, preview} = PromptPreview.reveal(evidence, 1, 1)

    assert preview.state == :deterministic_current_registry
    refute preview[:exact?]
    assert preview[:content_sha256_matches?]
    refute preview[:layer_version_matches?]
    assert preview.content =~ "<rol_asistente>"
  end

  test "rebuilds latest user message from retained redacted context only" do
    evidence =
      evidence_for("planner", "latest_user_message", String.duplicate("a", 64),
        source_metadata: %{"sequence" => 7}
      )

    context = %{
      redacted_context: %{
        messages: [
          %{
            sequence: 7,
            role: "user",
            content_redacted: "Escribe a ana@example.com con token aapv_wgt_secret"
          }
        ]
      }
    }

    assert {:ok, preview} = PromptPreview.reveal(evidence, 1, 1, context)

    assert preview.state == :redacted_preview
    assert preview.preview_type == "redacted_dynamic"
    assert preview.content =~ "[EMAIL]"
    assert preview.content =~ "[TOKEN]"
    refute preview.content =~ "ana@example.com"
    refute preview.content =~ "aapv_wgt_secret"
  end

  test "keeps model-output layers hash-only unavailable" do
    evidence =
      PromptEvidence.build(%{
        workflow_phase: "planner",
        metadata: %{"prompt_kind" => "planner"},
        layers: [
          %{
            "name" => "planner_json_output",
            "layer_id" => "planner_json_output",
            "tier" => "model_output",
            "format" => "json_schema",
            "messages" => [
              %{
                "role" => "model",
                "content_sha256" => String.duplicate("b", 64),
                "layer_id" => "planner_json_output",
                "layer_version" => PromptLayerRegistry.version()
              }
            ]
          }
        ]
      })

    assert {:ok, preview} = PromptPreview.reveal(evidence, 1, 1)

    assert preview.state == :hash_only_unavailable
    refute preview[:available?]
    assert is_nil(preview.content)
  end

  defp evidence_for(phase, layer_name, hash, opts \\ []) do
    PromptEvidence.build(%{
      workflow_phase: phase,
      metadata: %{"prompt_kind" => phase},
      layers: [
        %{
          "name" => layer_name,
          "messages" => [
            %{
              "role" => Keyword.get(opts, :role, "system"),
              "content_sha256" => hash,
              "layer_version" => Keyword.get(opts, :layer_version, PromptLayerRegistry.version()),
              "source_metadata" => Keyword.get(opts, :source_metadata, %{})
            }
          ]
        }
      ]
    })
  end

  defp sha256(content) do
    content
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
