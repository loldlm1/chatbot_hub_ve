defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultWorkflowTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultWorkflow

  test "prints a safe default workflow activation summary" do
    tenant = tenant_fixture()

    output =
      capture_io(fn ->
        DefaultWorkflow.run(["--tenant-public-id", tenant.public_id, "--activate"])
      end)

    assert output =~ "Phase 69 default workflow summary"
    assert output =~ "tenant.public_id: #{tenant.public_id}"
    assert output =~ "workflow.key: planned_tool_answer"
    assert output =~ "assignment.status: activated"
    assert output =~ "environment: staging"
    assert output =~ "rollout_scope: assignment_default"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
  end

  test "prints a safe default workflow disable summary" do
    tenant = tenant_fixture()

    capture_io(fn ->
      DefaultWorkflow.run(["--tenant-public-id", tenant.public_id, "--activate"])
    end)

    output =
      capture_io(fn ->
        DefaultWorkflow.run(["--tenant-public-id", tenant.public_id, "--disable"])
      end)

    assert output =~ "Phase 69 default workflow summary"
    assert output =~ "assignment.status: disabled"
    assert output =~ "rollout_scope: assignment_default"
  end

  test "rejects production and invalid options" do
    tenant = tenant_fixture()

    assert_raise Mix.Error, ~r/unsupported_environment/, fn ->
      DefaultWorkflow.run([
        "--tenant-public-id",
        tenant.public_id,
        "--environment",
        "production"
      ])
    end

    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      DefaultWorkflow.run(["--unknown-option"])
    end
  end
end
