defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Templates.PlannedToolAnswerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Templates.PlannedToolAnswer

  test "loads a runtime-safe planned_tool_answer source bundle" do
    bundle = PlannedToolAnswer.source_bundle()

    assert bundle.workflow_key == "planned_tool_answer"
    assert is_binary(bundle.mermaid_source)
    assert get_in(bundle.sidecar_json, ["workflow", "key"]) == "planned_tool_answer"

    assert get_in(bundle.compiled_workflow_json, ["workflow_version", "workflow_key"]) ==
             "planned_tool_answer"

    refute Map.has_key?(bundle.compiled_workflow_json, "example")
    refute Map.has_key?(bundle.compiled_workflow_json, "not_runtime_artifact")
    assert bundle.compiled_workflow_json["kind"] == "compiled_agentic_workflow"
    assert bundle.hash_status == "computed"
    assert bundle.graph_hash =~ ~r/^[a-f0-9]{64}$/
    assert bundle.sidecar_hash =~ ~r/^[a-f0-9]{64}$/
    assert bundle.compiled_hash =~ ~r/^[a-f0-9]{64}$/
    assert PlannedToolAnswer.safe?()
  end

  test "compiled template is accepted by the runtime compiler" do
    assert {:ok, workflow} =
             PlannedToolAnswer.source_bundle()
             |> Map.fetch!(:compiled_workflow_json)
             |> Compiler.compile()

    assert workflow.workflow_key == "planned_tool_answer"
    assert workflow.source_manifest["hash_status"] == "computed"
  end

  test "version attrs expose only safe template metadata" do
    attrs = PlannedToolAnswer.version_attrs()

    assert attrs.metadata["source"] == "phase_67_template_bootstrap"
    refute inspect(attrs.metadata) =~ "raw_prompt"
    refute inspect(attrs.metadata) =~ "authorization"
    refute inspect(attrs.metadata) =~ "token_digest"
    refute inspect(attrs.compiled_workflow_json) =~ "not_runtime_artifact"
  end
end
