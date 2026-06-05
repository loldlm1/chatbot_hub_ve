defmodule ChatbotHubVe.Chat.PromptManifestTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.AttemptContextManifest
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.LLM.Message, as: LLMMessage

  test "builds hash-only layer messages with prompt metadata and source tokens" do
    messages = [
      LLMMessage.new!(:system, "<rol_asistente>PRIVATE_PROMPT</rol_asistente>", %{
        context_layer: "final_answer_contract",
        source: "prompt_builder"
      }),
      LLMMessage.new!(:user, "Mi correo es ana@example.com", %{
        context_layer: "recent_transcript",
        sequence: 7,
        source: "recent_transcript"
      })
    ]

    manifest =
      PromptManifest.build(messages,
        transcript_messages: [%{sequence: 7}],
        metadata: %{"prompt_kind" => "final_answer"}
      )

    assert manifest["input_token_estimate"] > 0
    assert manifest["source_tokens"]["final_answer_contract"] > 0
    assert manifest["source_tokens"]["recent_transcript"] > 0
    assert manifest["transcript_range"] == %{"start_sequence" => 7, "end_sequence" => 7}

    assert [contract_layer, transcript_layer] = manifest["layers"]
    assert contract_layer["name"] == "final_answer_contract"
    assert contract_layer["layer_id"] == "final_answer_contract"
    assert contract_layer["tier"] == "stable"
    assert contract_layer["format"] == "xml"
    assert contract_layer["persistence_policy"] == "hash_only"

    assert [%{"role" => "system", "content_sha256" => hash, "token_estimate" => tokens}] =
             contract_layer["messages"]

    assert byte_size(hash) == 64
    assert tokens > 0

    assert transcript_layer["name"] == "recent_transcript"

    assert [%{"source_metadata" => %{"sequence" => 7, "source" => "recent_transcript"}}] =
             transcript_layer["messages"]

    refute inspect(manifest) =~ "PRIVATE_PROMPT"
    refute inspect(manifest) =~ "ana@example.com"
    refute inspect(manifest) =~ "\"content\""
  end

  test "recall snapshot stores source metadata without fragment text" do
    manifest =
      PromptManifest.build([],
        recall_context: %{
          enabled: true,
          status: "used",
          strategy: "lexical_overlap_v1",
          token_estimate: 12,
          fragments: [
            %{
              "sequence" => 3,
              "role" => "user",
              "content_redacted" => "PRIVATE_RECALL_FRAGMENT [EMAIL]",
              "score" => 0.42
            }
          ]
        }
      )

    assert manifest["recall"]["fragment_count"] == 1

    assert manifest["recall"]["fragment_sources"] == [
             %{"sequence" => 3, "role" => "user", "score" => 0.42}
           ]

    refute inspect(manifest["recall"]) =~ "PRIVATE_RECALL_FRAGMENT"
    refute inspect(manifest["recall"]) =~ "content_redacted"
  end

  test "attempt context manifest changeset scrubs unsafe legacy manifest fields" do
    changeset =
      AttemptContextManifest.create_changeset(%AttemptContextManifest{}, %{
        tenant_id: 1,
        chat_session_id: 2,
        llm_attempt_id: 3,
        workflow_phase: "final_answer",
        prompt_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 1,
        input_token_estimate: 20,
        layers: [
          %{
            "name" => "final_answer_contract",
            "content" => "PRIVATE_PROMPT_CONTENT",
            "messages" => [
              %{
                "role" => "system",
                "content" => "PRIVATE_MESSAGE_CONTENT",
                "raw_prompt" => "RAW_PROMPT",
                "content_sha256" => String.duplicate("a", 64),
                "token_estimate" => 20
              }
            ]
          }
        ],
        source_tokens: %{"final_answer_contract" => 20},
        recall: %{
          "fragments" => [%{"content_redacted" => "PRIVATE_RECALL"}],
          "token_estimate" => 5
        },
        metadata: %{
          "prompt" => "PRIVATE_PROMPT",
          "provider_request_body" => %{"content" => "RAW_PROVIDER_BODY"},
          "token" => "chv_wgt_SECRET",
          "prompt_kind" => "final_answer"
        }
      })

    assert changeset.valid?
    layers = Ecto.Changeset.get_change(changeset, :layers)
    recall = Ecto.Changeset.get_change(changeset, :recall)
    metadata = Ecto.Changeset.get_change(changeset, :metadata)

    assert [%{"messages" => [%{"content_sha256" => hash, "token_estimate" => 20}]}] = layers
    assert hash == String.duplicate("a", 64)
    assert recall == %{"token_estimate" => 5}
    assert metadata == %{"prompt_kind" => "final_answer"}

    safe_dump = inspect(%{layers: layers, recall: recall, metadata: metadata})
    refute safe_dump =~ "PRIVATE_PROMPT"
    refute safe_dump =~ "PRIVATE_MESSAGE"
    refute safe_dump =~ "PRIVATE_RECALL"
    refute safe_dump =~ "RAW_PROVIDER_BODY"
    refute safe_dump =~ "chv_wgt_SECRET"
    refute safe_dump =~ "\"content\""
  end
end
