defmodule AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjectionTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  test "projects persisted workflow version artifacts into stable safe metadata" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")
    version = workflow_version_fixture(scope, workflow)

    projection = WorkflowProjection.from_version(version)

    assert projection.workflow_key == "planned_tool_answer"
    assert projection.version_number == version.version_number
    assert projection.validation_status == "valid"
    assert projection.summary.node_count > 0
    assert projection.summary.edge_count > 0
    assert projection.summary.agent_count == 3
    assert projection.summary.tool_grant_count == 1
    assert projection.policies.retrieval_scope == "owner_derived"
    assert projection.policies.memory_read_layers > 0

    assert Enum.any?(projection.nodes, &(&1.id == "planner_initial"))
    assert Enum.any?(projection.edges, &(&1.from == "planner_initial"))
    assert Enum.any?(projection.agents, &(&1.name == "planner"))
    assert Enum.any?(projection.operations, &(&1.type == "execute_tools"))
    assert Enum.any?(projection.schemas, &(&1.name == "assistant_turn_plan"))
    assert Enum.any?(projection.prompts, &(&1.name == "planner_contract"))
    assert Enum.any?(projection.tool_grants, &(&1.id == "grant.storefront_catalog_read_only"))

    rendered = inspect(projection)
    refute rendered =~ "raw_prompt"
    refute rendered =~ "provider_response"
    refute rendered =~ "tool_result"
  end

  test "handles missing and malformed artifact sections without raising" do
    projection =
      WorkflowProjection.from_version(%WorkflowVersion{
        public_id: "wfv_projection_missing",
        version_number: 1,
        validation_status: "pending",
        hash_status: "placeholder",
        mermaid_source: nil,
        sidecar_json: %{"agents" => %{}, "operations" => "bad"},
        compiled_workflow_json: %{"nodes" => %{}, "edges" => nil},
        validation_report_json: %{"errors" => "bad"}
      })

    assert projection.mermaid_source == nil
    assert projection.agents == []
    assert projection.operations == []
    assert projection.nodes == []
    assert projection.edges == []
    assert projection.schemas == []
    assert projection.tool_grants == []
    assert projection.validation_issues == []
  end

  test "redacts unsafe values and omits non-whitelisted sensitive keys" do
    projection =
      WorkflowProjection.from_version(%WorkflowVersion{
        public_id: "wfv_projection_sensitive",
        version_number: 1,
        validation_status: "invalid",
        hash_status: "placeholder",
        mermaid_source: "flowchart TD\n  leak[\"Bearer abcdefghijklmnopqrstuvwxyz\"]",
        sidecar_json: %{
          "agents" => [
            %{
              "id" => "agent.leak",
              "custom_name" => "aapv_int_DO_NOT_RENDER",
              "type" => "json",
              "prompt_refs" => [
                %{
                  "name" => "safe_prompt_ref",
                  "body" => "raw prompt body DO_NOT_RENDER",
                  "token" => "aapv_int_PROMPT_DO_NOT_RENDER"
                }
              ]
            }
          ],
          "tool_grants" => [
            %{
              "id" => "grant.safe",
              "side_effect_class" => "read_only",
              "approval_required" => false,
              "tools" => [
                %{"name" => "search_catalog", "token" => "aapv_int_TOOL_DO_NOT_RENDER"}
              ]
            }
          ]
        },
        compiled_workflow_json: %{
          "nodes" => [
            %{"id" => "node_leak", "kind" => "agent", "label" => "password: supersecret"}
          ],
          "edges" => [
            %{
              "id" => "edge.leak",
              "from" => "node_leak",
              "to" => "done",
              "condition" => "token=aapv_int_EDGE"
            }
          ]
        },
        validation_report_json: %{
          "errors" => [
            %{"code" => "unsafe_schema_metadata", "message" => "aapv_int_ERROR_DO_NOT_RENDER"}
          ],
          "warnings" => [],
          "infos" => []
        }
      })

    rendered = inspect(projection)

    assert rendered =~ "[redacted unsafe value]"
    refute rendered =~ "aapv_int_DO_NOT_RENDER"
    refute rendered =~ "raw prompt body DO_NOT_RENDER"
    refute rendered =~ "aapv_int_PROMPT_DO_NOT_RENDER"
    refute rendered =~ "aapv_int_TOOL_DO_NOT_RENDER"
    refute rendered =~ "aapv_int_EDGE"
    refute rendered =~ "aapv_int_ERROR_DO_NOT_RENDER"
    refute rendered =~ "supersecret"
  end
end
