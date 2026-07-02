defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.AuthorizerTest do
  use ExUnit.Case, async: true

  import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Authorizer

  setup do
    {:ok, workflow} = Compiler.compile(runtime_safe_compiled_workflow_fixture())
    %{workflow: workflow, node: workflow.node_index["tool_orchestrator"]}
  end

  test "allows current read-only catalog calls", %{workflow: workflow, node: node} do
    assert {:ok, [call], metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "search_catalog", "arguments" => %{"query" => "camisa", "limit" => 1}}
             ])

    assert call.name == "search_catalog"
    assert metadata["tool_authorization_status"] == "authorized"
    assert metadata["tool_names"] == ["search_catalog"]
    assert metadata["retrieval_policy_status"] == "valid"
    assert metadata["retrieval_policy_ref"] == "policy.context.storefront_context_v1"
    assert metadata["retrieval_top_k"] == 5
    refute inspect(metadata) =~ "camisa"
  end

  test "blocks read-only tools when retrieval policy is invalid", %{
    workflow: workflow,
    node: node
  } do
    context_policy =
      update_in(workflow.context_policy, ["retrieval", "top_k"], fn _value -> 20 end)

    workflow = %{workflow | context_policy: context_policy}

    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "search_catalog", "arguments" => %{"query" => "camisa", "limit" => 1}}
             ])

    assert issue.code == "unauthorized_tool_call"
    assert metadata["tool_authorization_status"] == "blocked"
    assert metadata["blocked_reason"] == "invalid_retrieval_policy"
    assert metadata["retrieval_policy_status"] == "blocked"
    refute inspect(metadata) =~ "camisa"
  end

  test "rejects unknown tools without echoing arguments", %{workflow: workflow, node: node} do
    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "checkout", "arguments" => %{"note" => "private"}}
             ])

    assert issue.code == "unauthorized_tool_call"
    assert metadata["tool_authorization_status"] == "blocked"
    assert metadata["blocked_reason"] == "unknown_tool"
    refute inspect(issue) =~ "private"
    refute inspect(metadata) =~ "private"
  end

  test "rejects known tools that are absent from the grant", %{node: node} do
    compiled =
      update_in(
        runtime_safe_compiled_workflow_fixture(),
        ["tool_grants", Access.at(0), "tools"],
        fn
          tools -> Enum.reject(tools, &(&1["name"] == "search_products"))
        end
      )

    assert {:ok, workflow} = Compiler.compile(compiled)

    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "search_products", "arguments" => %{"query" => "camisa", "limit" => 1}}
             ])

    assert issue.code == "unauthorized_tool_call"
    assert metadata["blocked_reason"] == "tool_not_granted"
  end

  test "rejects invalid arguments through schema validation", %{workflow: workflow, node: node} do
    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "search_catalog", "arguments" => %{"limit" => 1}}
             ])

    assert issue.code == "invalid_tool_argument_schema"
    assert metadata["tool_authorization_status"] == "blocked"
  end

  test "rejects approval-required grants without server-owned approval", %{
    workflow: workflow,
    node: node
  } do
    grant = workflow.tool_grant_index[node.tool_grant_ref]
    grant = %{grant | approval_required: true}
    workflow = %{workflow | tool_grants: [grant], tool_grant_index: %{grant.id => grant}}

    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{
                 "tool" => "search_catalog",
                 "arguments" => %{"query" => "camisa", "approval_present" => true}
               }
             ])

    assert issue.code == "tool_approval_missing"
    assert metadata["blocked_reason"] == "tool_approval_missing"
    refute inspect(metadata) =~ "approval_present"
  end

  test "allows approval-required read-only calls only with server-owned approval state", %{
    workflow: workflow,
    node: node
  } do
    grant = workflow.tool_grant_index[node.tool_grant_ref]
    grant = %{grant | approval_required: true}
    workflow = %{workflow | tool_grants: [grant], tool_grant_index: %{grant.id => grant}}

    assert {:ok, [_call], metadata} =
             Authorizer.authorize(
               workflow,
               node,
               [%{"tool" => "search_catalog", "arguments" => %{"query" => "camisa"}}],
               approval_present?: true
             )

    assert metadata["tool_authorization_status"] == "authorized"
    assert metadata["approval_required"] == true
  end

  test "rejects non-executable side-effect classes in phase 62", %{workflow: workflow, node: node} do
    grant = workflow.tool_grant_index[node.tool_grant_ref]
    grant = %{grant | side_effect_class: "admin", approval_required: true}
    workflow = %{workflow | tool_grants: [grant], tool_grant_index: %{grant.id => grant}}

    assert {:error, issue, metadata} =
             Authorizer.authorize(workflow, node, [
               %{"tool" => "search_catalog", "arguments" => %{"query" => "camisa"}}
             ])

    assert issue.code == "unauthorized_tool_call"
    assert metadata["blocked_reason"] == "side_effect_class_not_executable"
  end

  test "rejects unsupported runtime scopes", %{workflow: workflow, node: node} do
    assert {:error, issue, metadata} =
             Authorizer.authorize(
               workflow,
               node,
               [%{"tool" => "search_catalog", "arguments" => %{"query" => "camisa"}}],
               scope_kind: "admin_console"
             )

    assert issue.code == "unauthorized_tool_call"
    assert metadata["blocked_reason"] == "scope_not_allowed"
  end
end
