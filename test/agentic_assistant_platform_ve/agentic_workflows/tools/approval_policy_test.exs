defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicyTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy

  test "defines the current side-effect taxonomy" do
    assert ApprovalPolicy.side_effect_classes() == [
             "read_only",
             "write",
             "external_side_effect",
             "money",
             "admin",
             "destructive"
           ]
  end

  test "allows read-only execution without approval in phase 62" do
    assert ApprovalPolicy.validate_grant_policy("read_only", false) == :ok
    assert ApprovalPolicy.executable_in_phase62?("read_only")
    refute ApprovalPolicy.approval_required?("read_only")
    assert ApprovalPolicy.runtime_decision("read_only", false) == :ok
  end

  test "requires approval and blocks high-impact classes in phase 62" do
    for class <- ["write", "external_side_effect", "money", "admin", "destructive"] do
      assert ApprovalPolicy.approval_required?(class)
      refute ApprovalPolicy.executable_in_phase62?(class)
      assert ApprovalPolicy.validate_grant_policy(class, true) == :ok
      assert ApprovalPolicy.validate_grant_policy(class, false) == {:error, :approval_required}

      assert ApprovalPolicy.runtime_decision(class, true, approval_present?: true) ==
               {:error, :side_effect_class_not_executable}
    end
  end

  test "fails closed for unknown classes and malformed approval flags" do
    assert ApprovalPolicy.validate_class("external_read") == {:error, :unknown_side_effect_class}

    assert ApprovalPolicy.validate_grant_policy("external_read", true) ==
             {:error, :unknown_side_effect_class}

    assert ApprovalPolicy.validate_grant_policy("read_only", "false") ==
             {:error, :invalid_approval_requirement}

    assert ApprovalPolicy.runtime_decision("external_read", true) ==
             {:error, :unknown_side_effect_class}
  end

  test "blocks approval-required read-only calls without server-owned approval state" do
    assert ApprovalPolicy.runtime_decision("read_only", true) == {:error, :tool_approval_missing}
    assert ApprovalPolicy.runtime_decision("read_only", true, approval_present?: true) == :ok
  end

  test "keeps future approval-gated examples safe and non-executable" do
    grant = future_approval_required_tool_grant_fixture()

    assert ArtifactSafety.safe?(grant)
    assert grant["phase_62_executable"] == false
    assert ApprovalPolicy.validate_grant_policy(grant["side_effect_class"], true) == :ok
    refute ApprovalPolicy.executable_in_phase62?(grant["side_effect_class"])

    assert ApprovalPolicy.runtime_decision(
             grant["side_effect_class"],
             grant["approval_required"],
             approval_present?: true
           ) == {:error, :side_effect_class_not_executable}
  end
end
