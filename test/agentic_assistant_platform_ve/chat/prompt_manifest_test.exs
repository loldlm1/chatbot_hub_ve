defmodule AgenticAssistantPlatformVe.Chat.PromptManifestTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.AttemptContextManifest
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage

  test "builds hash-only layer messages with prompt metadata and source tokens" do
    messages = [
      LLMMessage.new!(:system, "<rol_asistente>PRIVATE_PROMPT</rol_asistente>", %{
        context_layer: "final_answer_contract",
        source: "prompt_builder"
      }),
      LLMMessage.new!(
        :system,
        "<contexto_de_evidencia>PRIVATE_CONTEXT</contexto_de_evidencia>",
        %{
          context_layer: "grounding_context",
          source: "prompt_builder"
        }
      ),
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
    assert manifest["source_tokens"]["grounding_context"] > 0
    assert manifest["source_tokens"]["recent_transcript"] > 0
    assert manifest["transcript_range"] == %{"start_sequence" => 7, "end_sequence" => 7}

    assert [contract_layer, context_layer, transcript_layer] = manifest["layers"]
    assert contract_layer["name"] == "final_answer_contract"
    assert contract_layer["layer_id"] == "final_answer_contract"
    assert contract_layer["tier"] == "stable"
    assert contract_layer["format"] == "xml"
    assert contract_layer["persistence_policy"] == "hash_only"

    assert [%{"role" => "system", "content_sha256" => hash, "token_estimate" => tokens}] =
             contract_layer["messages"]

    assert byte_size(hash) == 64
    assert tokens > 0

    assert context_layer["name"] == "grounding_context"
    assert context_layer["tier"] == "context"
    assert transcript_layer["name"] == "recent_transcript"
    assert transcript_layer["tier"] == "volatile"

    assert %{
             "stable_hash" => stable_hash,
             "context_hash" => context_hash,
             "volatile_hash" => volatile_hash
           } = manifest["tier_hashes"]

    assert byte_size(stable_hash) == 64
    assert byte_size(context_hash) == 64
    assert byte_size(volatile_hash) == 64
    assert manifest["metadata"]["tier_hashes"] == manifest["tier_hashes"]

    assert [%{"source_metadata" => %{"sequence" => 7, "source" => "recent_transcript"}}] =
             transcript_layer["messages"]

    refute inspect(manifest) =~ "PRIVATE_PROMPT"
    refute inspect(manifest) =~ "PRIVATE_CONTEXT"
    refute inspect(manifest) =~ "ana@example.com"
    refute inspect(manifest) =~ "\"content\""
  end

  test "tier hashes are deterministic and change only for their tier" do
    messages = [
      LLMMessage.new!(:system, "<rol_asistente>stable</rol_asistente>", %{
        context_layer: "final_answer_contract"
      }),
      LLMMessage.new!(:system, "<contexto_de_evidencia>context</contexto_de_evidencia>", %{
        context_layer: "grounding_context"
      }),
      LLMMessage.new!(:user, "volatile", %{context_layer: "recent_transcript"})
    ]

    manifest = PromptManifest.build(messages, metadata: %{"prompt_kind" => "final_answer"})
    same_manifest = PromptManifest.build(messages, metadata: %{"prompt_kind" => "final_answer"})

    changed_manifest =
      PromptManifest.build(
        [
          LLMMessage.new!(:system, "<rol_asistente>stable changed</rol_asistente>", %{
            context_layer: "final_answer_contract"
          })
          | tl(messages)
        ],
        metadata: %{"prompt_kind" => "final_answer"}
      )

    assert manifest["tier_hashes"] == same_manifest["tier_hashes"]
    assert manifest["metadata"]["tier_hashes"] == manifest["tier_hashes"]

    refute manifest["tier_hashes"]["stable_hash"] ==
             changed_manifest["tier_hashes"]["stable_hash"]

    assert manifest["tier_hashes"]["context_hash"] ==
             changed_manifest["tier_hashes"]["context_hash"]

    assert manifest["tier_hashes"]["volatile_hash"] ==
             changed_manifest["tier_hashes"]["volatile_hash"]

    refute inspect(manifest["tier_hashes"]) =~ "stable changed"
    refute inspect(manifest["tier_hashes"]) =~ "<rol_asistente>"
    refute inspect(manifest["tier_hashes"]) =~ "<contexto_de_evidencia>"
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
              },
              %{
                "role" => "user",
                "content" => "LEGACY_CONTENT_WITHOUT_HASH",
                "token_estimate" => 8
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
          "token" => "aapv_wgt_SECRET",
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
    assert metadata["prompt_kind"] == "final_answer"
    assert byte_size(metadata["tier_hashes"]["stable_hash"]) == 64

    safe_dump = inspect(%{layers: layers, recall: recall, metadata: metadata})
    refute safe_dump =~ "PRIVATE_PROMPT"
    refute safe_dump =~ "PRIVATE_MESSAGE"
    refute safe_dump =~ "LEGACY_CONTENT_WITHOUT_HASH"
    refute safe_dump =~ "PRIVATE_RECALL"
    refute safe_dump =~ "RAW_PROVIDER_BODY"
    refute safe_dump =~ "aapv_wgt_SECRET"
    refute safe_dump =~ "\"content\""
  end

  test "unsafe persisted field count detects nested forbidden aliases without counting structure" do
    safe_manifest = %{
      "layers" => [
        %{
          "name" => "final_answer_contract",
          "messages" => [
            %{
              "role" => "system",
              "content_sha256" => String.duplicate("a", 64),
              "source_metadata" => %{"sequence" => 1}
            }
          ]
        }
      ],
      "metadata" => %{"prompt_kind" => "final_answer"}
    }

    assert PromptManifest.unsafe_persisted_field_count(safe_manifest) == 0

    unsafe_manifest =
      put_in(
        safe_manifest,
        ["layers", Access.at(0), "messages", Access.at(0), "source_metadata"],
        %{
          "nested" => [
            %{"content_redacted" => "PRIVATE"},
            %{"provider_response_body" => %{"reasoning" => "PRIVATE"}}
          ]
        }
      )

    assert PromptManifest.unsafe_persisted_field_count(unsafe_manifest) == 2
  end

  test "manifest metadata uses an explicit root allowlist" do
    manifest =
      PromptManifest.build([],
        metadata: %{
          "prompt_kind" => "planner",
          "planner_stage" => "initial_plan",
          "unexpected_debug_payload" => %{"safe_looking_key" => "PRIVATE"}
        }
      )

    assert manifest["metadata"]["prompt_kind"] == "planner"
    assert manifest["metadata"]["planner_stage"] == "initial_plan"
    refute Map.has_key?(manifest["metadata"], "unexpected_debug_payload")
  end

  test "planner manifests include runtime capability layer with reconciled source totals" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Agrega este producto al carrito")

    assert {:ok, prompt} =
             PromptBuilder.build_planner(scope, session, user_message,
               llm_opts: [
                 native_tool_orchestration: true,
                 max_native_tool_rounds: 2,
                 live_facts_enabled: false
               ]
             )

    assert layer =
             Enum.find(prompt.context_manifest["layers"], &(&1["name"] == "runtime_capabilities"))

    assert layer["layer_id"] == "runtime_capability_manifest"
    assert layer["tier"] == "context"
    assert layer["persistence_policy"] == "hash_only"

    assert prompt.context_manifest["source_tokens"]["runtime_capabilities"] ==
             layer["token_estimate"]

    assert [%{"source_metadata" => %{"capability_manifest" => capability_manifest}}] =
             layer["messages"]

    assert "add_to_cart" in capability_manifest["currently_unavailable_ids"]
    assert "raw_credentials" in capability_manifest["never_allowed_ids"]
    assert capability_manifest["tool_inventory"]["tool_count"] == 2

    source_total =
      prompt.context_manifest["source_tokens"]
      |> Map.values()
      |> Enum.sum()

    assert source_total == prompt.context_manifest["input_token_estimate"]
    refute inspect(capability_manifest) =~ scope.tenant_public_id
    refute inspect(prompt.context_manifest) =~ "Agrega este producto"
  end
end
