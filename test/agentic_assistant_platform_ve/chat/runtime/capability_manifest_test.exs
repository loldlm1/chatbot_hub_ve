defmodule AgenticAssistantPlatformVe.Chat.Runtime.CapabilityManifestTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Runtime.CapabilityManifest
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState

  test "builds a tenant-scoped safe manifest from runtime tool settings" do
    scope = scope_fixture()

    manifest =
      CapabilityManifest.build(scope,
        llm_opts: [
          native_tool_orchestration: true,
          max_native_tool_rounds: 2,
          live_facts_enabled: true
        ],
        workflow_state:
          WorkflowState.new(
            workflow_contract: "planned_tool_answer",
            max_native_tool_rounds: 2
          )
      )

    assert manifest["version"] == "runtime_capability_manifest_v1"
    assert manifest["scope"]["tenant_public_id_sha256"] =~ ~r/^[a-f0-9]{64}$/
    assert manifest["scope"]["tenant_status"] == scope.status
    refute inspect(manifest) =~ scope.tenant_public_id

    assert manifest["runtime"]["workflow_contract"] == "planned_tool_answer"
    assert manifest["runtime"]["max_native_tool_rounds"] == 2
    assert manifest["runtime"]["live_facts_enabled"] == true
    assert manifest["commerce_contract"]["mode"] == "read_only"

    assert manifest["tool_inventory"]["tool_names"] == [
             "search_catalog",
             "get_product_context",
             "get_live_facts"
           ]

    available_ids = capability_ids(manifest["available_capabilities"])
    assert available_ids == ["catalog_search", "product_context", "live_facts"]

    unavailable_ids = capability_ids(manifest["currently_unavailable"])
    assert "add_to_cart" in unavailable_ids
    assert "checkout" in unavailable_ids
    refute "live_facts" in unavailable_ids

    never_allowed_ids = capability_ids(manifest["never_allowed"])
    assert "raw_credentials" in never_allowed_ids
    assert "cross_tenant_data" in never_allowed_ids

    assert manifest["audit"]["tool_count"] == 3
    assert manifest["audit"]["manifest_sha256"] =~ ~r/^[a-f0-9]{64}$/
    assert manifest["audit"]["tool_names_sha256"] =~ ~r/^[a-f0-9]{64}$/
  end

  test "marks mutable commerce as currently unavailable, not never allowed" do
    scope = scope_fixture()

    manifest =
      CapabilityManifest.build(scope,
        llm_opts: [
          native_tool_orchestration: true,
          max_native_tool_rounds: 2,
          live_facts_enabled: false
        ]
      )

    unavailable_ids = capability_ids(manifest["currently_unavailable"])
    never_allowed_ids = capability_ids(manifest["never_allowed"])

    assert "add_to_cart" in unavailable_ids
    assert "checkout" in unavailable_ids
    assert "live_facts" in unavailable_ids
    refute "add_to_cart" in never_allowed_ids
    refute "checkout" in never_allowed_ids
  end

  test "derives empty tool inventory when native tools are disabled" do
    scope = scope_fixture()

    manifest =
      CapabilityManifest.build(scope,
        llm_opts: [
          native_tool_orchestration: false,
          max_native_tool_rounds: 0,
          live_facts_enabled: true
        ]
      )

    assert manifest["tool_inventory"]["status"] == "unavailable"
    assert manifest["tool_inventory"]["tool_count"] == 0
    assert manifest["tool_inventory"]["tool_names"] == []
    assert manifest["available_capabilities"] == []
    assert "add_to_cart" in capability_ids(manifest["currently_unavailable"])
  end

  test "builds organization runtime manifest with safe assistant scope labels" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    manifest =
      CapabilityManifest.build(runtime_scope,
        llm_opts: [native_tool_orchestration: true, live_facts_enabled: true]
      )

    assert manifest["scope"]["scope_type"] == "organization"
    assert manifest["scope"]["assistant_role"] == "organization_catalog"
    assert manifest["scope"]["allowed_tenant_count"] == 1
    assert manifest["scope"]["knowledge_scope_mode"] == "allowed_tenant_set"
    assert manifest["scope"]["organization_public_id_sha256"] =~ ~r/^[a-f0-9]{64}$/
    assert manifest["scope"]["assistant_public_id_sha256"] =~ ~r/^[a-f0-9]{64}$/
    assert manifest["commerce_contract"]["mode"] == "read_only"
    assert "checkout" in capability_ids(manifest["currently_unavailable"])
    assert "raw_credentials" in capability_ids(manifest["never_allowed"])

    rendered = CapabilityManifest.render(manifest)
    assert rendered =~ "<scope_type>organization</scope_type>"
    assert rendered =~ "<assistant_role>organization_catalog</assistant_role>"
    assert rendered =~ "<allowed_tenant_count>1</allowed_tenant_count>"
    refute rendered =~ organization.public_id
    refute rendered =~ assistant.public_id
  end

  test "renders bounded XML and an audit projection without raw identifiers" do
    scope = scope_fixture()
    manifest = CapabilityManifest.build(scope)

    rendered = CapabilityManifest.render(manifest)
    projection = CapabilityManifest.audit_projection(manifest)

    assert rendered =~ "<runtime_capability_manifest>"
    assert rendered =~ "<currently_unavailable>"
    assert String.length(rendered) <= CapabilityManifest.prompt_character_budget()

    assert projection["current_runtime_note"] =~ "current runtime capabilities"

    assert projection["currently_unavailable_ids"] ==
             capability_ids(manifest["currently_unavailable"])

    assert projection["never_allowed_ids"] == capability_ids(manifest["never_allowed"])

    safe_dump = inspect(%{rendered: rendered, projection: projection})
    refute safe_dump =~ scope.tenant_public_id
    refute safe_dump =~ "raw_prompt"
    refute safe_dump =~ "provider_response"
  end

  defp capability_ids(capabilities) do
    Enum.map(capabilities, & &1["id"])
  end
end
