defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultReadyTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Audit
  alias Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultReady

  test "prints a safe verify-only default readiness summary" do
    %{tenant: tenant, version: version, assignment: assignment, live_eval: live_eval} =
      default_ready_fixture()

    output =
      capture_io(fn ->
        DefaultReady.run(["--tenant-public-id", tenant.public_id])
      end)

    assert output =~ "Phase 69 default readiness summary"
    assert output =~ "readiness.status: default_unsealed"
    assert output =~ "readiness.preflight: ready"
    assert output =~ "readiness.seal: missing"
    assert output =~ "default.scope: staging.assignment_default"
    assert output =~ "workflow_version.public_id: #{version.public_id}"
    assert output =~ "assignment.public_id: #{assignment.public_id}"
    assert output =~ "assignment.status: active"
    assert output =~ "deterministic_gate.status: passed"
    assert output =~ "live_eval.status: passed"
    assert output =~ "live_eval.public_id: #{live_eval.public_id}"
    refute output =~ "raw_token"
    refute output =~ "token_digest"
    refute output =~ "authorization"
    refute output =~ "raw_prompt"
  end

  test "records a safe default readiness seal" do
    %{tenant: tenant, runtime_scope: runtime_scope, version: version} = default_ready_fixture()

    output =
      capture_io(fn ->
        DefaultReady.run(["--tenant-public-id", tenant.public_id, "--seal"])
      end)

    assert output =~ "readiness.status: default_ready"
    assert output =~ "readiness.seal: sealed"

    assert [event] =
             Audit.list_events(
               tenant_id: runtime_scope.tenant_id,
               action: "runtime.agentic_workflow.default_readiness"
             )

    assert event.target_id == version.public_id
    assert event.metadata["readiness_status"] == "default_ready"
    refute inspect(event.metadata) =~ "raw_prompt"
  end

  test "rejects production and invalid options" do
    tenant = tenant_fixture()

    assert_raise Mix.Error, ~r/unsupported_environment/, fn ->
      DefaultReady.run([
        "--tenant-public-id",
        tenant.public_id,
        "--environment",
        "production"
      ])
    end

    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      DefaultReady.run(["--unknown-option"])
    end
  end

  defp default_ready_fixture do
    tenant = tenant_fixture()
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    %{
      tenant: tenant,
      runtime_scope: runtime_scope,
      workflow: workflow,
      version: version,
      assignment: assignment,
      live_eval: live_eval
    }
  end
end
