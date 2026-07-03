defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadataTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata

  test "projects only safe runtime adoption fields" do
    metadata =
      AdoptionMetadata.project(%{
        workflow_runtime_source: "assignment",
        workflow_key: "planned_tool_answer",
        workflow_public_id: "wfw_public",
        workflow_version_public_id: "wfv_public",
        assignment_public_id: "wfa_public",
        environment: "staging",
        rollout_scope: "assignment_live",
        gate_decision_public_id: "wfg_public",
        eval_run_public_id: "wfe_public",
        graph_hash: String.duplicate("a", 64),
        compiler_version: "phase_67",
        adoption_decision: "selected",
        raw_prompt: "private prompt",
        token_digest: "private digest"
      })

    assert metadata["workflow_runtime_source"] == "assignment"
    assert metadata["workflow_version_public_id"] == "wfv_public"
    refute Map.has_key?(metadata, "raw_prompt")
    refute Map.has_key?(metadata, "token_digest")
    assert ArtifactSafety.safe?(metadata)
  end

  test "rejects unsafe values even when they are attached to allowed keys" do
    metadata =
      AdoptionMetadata.project(%{
        workflow_runtime_source: "assignment",
        adoption_decision: "blocked",
        blocked_reason: "Bearer private-token"
      })

    assert metadata == %{
             "workflow_runtime_source" => "assignment",
             "adoption_decision" => "blocked",
             "blocked_reason" => "unsafe_metadata"
           }

    assert ArtifactSafety.safe?(metadata)
  end
end
