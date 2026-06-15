defmodule AgenticAssistantPlatformVe.AdminOperations.PromptEvidenceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.PromptEvidence

  test "builds summary, diagnostics, formats, and reconciled budget from a safe manifest" do
    hash = String.duplicate("a", 64)

    evidence =
      PromptEvidence.build(%{
        id: 123,
        llm_attempt_id: 456,
        workflow_phase: "final_answer",
        input_message_count: 3,
        input_token_estimate: 70,
        source_tokens: %{"final_answer_contract" => 40, "workflow_state" => 30},
        metadata: %{
          "prompt_kind" => "final_answer",
          "prompt_variant" => "planned_tool_answer",
          "prompt_window" => %{
            "policy" => "phase_50_layer_window_v1",
            "hard_input_cap_tokens" => 100,
            "selected_message_count" => 2,
            "omitted_count" => 1,
            "omitted_token_estimate" => 25,
            "omitted_layers" => [
              %{
                "layer" => "recent_transcript",
                "tier" => "volatile",
                "role" => "user",
                "token_estimate" => 25,
                "required" => false,
                "reason" => "optional_overflow"
              }
            ]
          }
        },
        layers: [
          %{
            "name" => "final_answer_contract",
            "token_estimate" => 40,
            "messages" => [
              %{
                "role" => "system",
                "content_sha256" => hash,
                "token_estimate" => 40,
                "raw_prompt" => "PRIVATE_PROMPT"
              }
            ]
          },
          %{
            "name" => "workflow_state",
            "format" => "json",
            "token_estimate" => 30,
            "messages" => [
              %{
                "role" => "system",
                "format" => "json",
                "content_sha256" => String.duplicate("b", 64),
                "token_estimate" => 30
              }
            ]
          }
        ]
      })

    assert evidence.evidence_contract == "prompt_evidence_v1"
    assert evidence.summary.workflow_phase == "final_answer"
    assert evidence.summary.format_label == "XML"
    assert evidence.summary.selected_layer_count == 2
    assert evidence.summary.omitted_layer_count == 1
    assert evidence.summary.message_count == 2
    assert evidence.budget.state == :reconciled
    assert evidence.budget.utilization_percent == 70
    assert evidence.diagnostics.source_reconciliation.source_total_tokens == 70
    assert evidence.diagnostics.format_sources["registry"] == 2

    [contract_layer, workflow_layer] = evidence.layers
    assert contract_layer.format_label == "XML"
    assert contract_layer.format_source == "registry"
    assert contract_layer.preview.state == :deterministic_current_registry
    assert contract_layer.preview[:revealable?]
    assert workflow_layer.format_label == "XML"
    assert workflow_layer.format_source == "registry"
    assert workflow_layer.preview.state == :redacted_preview

    [message] = contract_layer.messages
    assert message.content_sha256_short == String.slice(hash, 0, 12)
    assert message.preview.state == :deterministic_current_registry
    assert message.representation.label == "XML"
    assert message.representation.content =~ "<prompt_message>"
    refute inspect(evidence) =~ "PRIVATE_PROMPT"

    assert [omitted] = evidence.omitted_layers
    assert omitted.name == "recent_transcript"
    assert omitted.explanation =~ "Optional layer"
    assert evidence.raw_safe_metadata.raw_prompt_available? == false
  end

  test "marks source totals as mismatched instead of inferring missing values" do
    evidence =
      PromptEvidence.build(%{
        workflow_phase: "planner",
        input_token_estimate: 99,
        source_tokens: %{"workflow_state" => 10},
        layers: [
          %{
            "name" => "workflow_state",
            "token_estimate" => 10,
            "messages" => [
              %{
                "role" => "system",
                "content_sha256" => String.duplicate("c", 64),
                "token_estimate" => 10
              }
            ]
          }
        ]
      })

    assert evidence.budget.state == :mismatch
    assert evidence.budget.source_mismatch_tokens == 89
    assert evidence.diagnostics.source_reconciliation.layer_mismatch_tokens == 89
  end

  test "preserves legacy unregistered format labels without guessing from messages" do
    evidence =
      PromptEvidence.build(%{
        workflow_phase: "planner",
        input_token_estimate: 5,
        source_tokens: %{"legacy_policy" => 5},
        layers: [
          %{
            "name" => "legacy_policy",
            "format" => "markdown",
            "token_estimate" => 5,
            "messages" => [
              %{
                "role" => "system",
                "format" => "markdown",
                "content_sha256" => String.duplicate("d", 64),
                "token_estimate" => 5
              }
            ]
          }
        ]
      })

    assert [layer] = evidence.layers
    assert layer.format_label == "Markdown"
    assert layer.format_source == "stored_manifest"

    assert layer.messages |> hd() |> Map.fetch!(:representation) |> Map.fetch!(:label) ==
             "Markdown"
  end

  test "surfaces runtime capability manifest as safe admin evidence" do
    hash = String.duplicate("e", 64)

    evidence =
      PromptEvidence.build(%{
        workflow_phase: "planner",
        input_message_count: 1,
        input_token_estimate: 42,
        source_tokens: %{"runtime_capabilities" => 42},
        metadata: %{"prompt_kind" => "planner"},
        layers: [
          %{
            "name" => "runtime_capabilities",
            "layer_id" => "runtime_capability_manifest",
            "token_estimate" => 42,
            "messages" => [
              %{
                "role" => "system",
                "content_sha256" => hash,
                "token_estimate" => 42,
                "source_metadata" => %{
                  "capability_manifest" => %{
                    "current_runtime_note" =>
                      "These are current runtime capabilities, not permanent future feature restrictions.",
                    "workflow_contract" => "planned_tool_answer",
                    "tool_inventory" => %{
                      "tool_count" => 2,
                      "tool_names" => ["search_catalog", "get_product_context"]
                    },
                    "available_capability_ids" => ["catalog_search", "product_context"],
                    "currently_unavailable_ids" => ["add_to_cart", "checkout"],
                    "never_allowed_ids" => ["raw_credentials", "cross_tenant_data"],
                    "audit" => %{"manifest_sha256" => String.duplicate("f", 64)}
                  }
                }
              }
            ]
          }
        ]
      })

    assert evidence.summary.runtime_capability_layer_count == 1
    assert evidence.summary.runtime_currently_unavailable_count == 2

    runtime = evidence.diagnostics.runtime_capabilities
    assert runtime.current_runtime_note =~ "current runtime capabilities"
    assert runtime.tool_count == 2
    assert runtime.available_capability_ids == ["catalog_search", "product_context"]
    assert runtime.currently_unavailable_ids == ["add_to_cart", "checkout"]
    assert runtime.never_allowed_ids == ["raw_credentials", "cross_tenant_data"]
    assert runtime.manifest_hashes == [String.duplicate("f", 64)]

    [layer] = evidence.layers
    assert layer.name == "runtime_capabilities"
    assert layer.preview.state == :redacted_preview

    [message] = layer.messages
    assert message.preview.state == :redacted_preview

    assert message.source_metadata["capability_manifest"]["currently_unavailable_ids"] == [
             "add_to_cart",
             "checkout"
           ]

    refute inspect(evidence) =~ "PRIVATE_PROMPT"
    refute inspect(evidence) =~ "provider_response"
  end
end
