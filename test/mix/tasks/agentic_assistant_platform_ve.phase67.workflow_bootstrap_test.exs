defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase67.WorkflowBootstrapTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase67.WorkflowBootstrap

  test "prints a safe bootstrap summary for one tenant" do
    tenant = tenant_fixture()

    output =
      capture_io(fn ->
        WorkflowBootstrap.run(["--tenant-public-id", tenant.public_id])
      end)

    assert output =~ "Phase 67 workflow bootstrap summary"
    assert output =~ "tenant.public_id: #{tenant.public_id}"
    assert output =~ "workflow.key: planned_tool_answer"
    assert output =~ "assignment.status: not_activated"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
  end

  test "rejects invalid options" do
    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      WorkflowBootstrap.run(["--unknown-option"])
    end
  end
end
