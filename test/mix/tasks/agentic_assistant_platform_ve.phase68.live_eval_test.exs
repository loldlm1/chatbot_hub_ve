defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase68.LiveEvalTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Seeds
  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase68.LiveEval

  test "prints a safe verify-only live eval summary for one tenant" do
    tenant = tenant_fixture()

    assert {:ok, %{phase67_workflow_bootstrap: _summary}} =
             Seeds.phase67_workflow_bootstrap(
               tenant_public_id: tenant.public_id,
               rollout_scope: "assignment_canary",
               activate: true
             )

    output =
      capture_io(fn ->
        LiveEval.run(["--tenant-public-id", tenant.public_id])
      end)

    assert output =~ "Phase 68 live provider readiness eval summary"
    assert output =~ "tenant.public_id: #{tenant.public_id}"
    assert output =~ "workflow.key: planned_tool_answer"
    assert output =~ "live_eval.status: missing"
    assert output =~ "live_eval.runner: live_provider_readiness"
    assert output =~ "rollout_scope: assignment_canary"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
    refute output =~ "provider_response"
  end

  test "rejects invalid options" do
    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      LiveEval.run(["--unknown-option"])
    end
  end
end
