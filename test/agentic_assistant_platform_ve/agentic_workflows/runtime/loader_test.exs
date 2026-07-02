defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LoaderTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompileError
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

  test "loads and compiles an active tenant workflow version" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    version =
      workflow_version_fixture(runtime_scope, workflow, runtime_safe_version_attrs(workflow))

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "shadow"
      )

    assert {:ok, loaded} =
             Loader.load_active(runtime_scope, "storefront", "staging", rollout_scope: "shadow")

    assert loaded.assignment.id == assignment.id
    assert loaded.workflow.id == workflow.id
    assert loaded.workflow_version.id == version.id
    assert loaded.compiled_workflow.workflow_key == workflow.key
  end

  test "runtime entrypoint exposes the optional loader without changing chat defaults" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    version =
      workflow_version_fixture(runtime_scope, workflow, runtime_safe_version_attrs(workflow))

    _assignment = assignment_fixture(runtime_scope, version, "storefront")

    assert {:ok, loaded} = Runtime.load_active(runtime_scope, "storefront", "development")
    assert loaded.compiled_workflow.workflow_key == workflow.key
  end

  test "loads organization catalog assignments through organization runtime scope" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization)

    version =
      workflow_version_fixture(organization, workflow, runtime_safe_version_attrs(workflow))

    assignment =
      assignment_fixture(runtime_scope, version, "organization_catalog",
        environment: "production",
        rollout_scope: "default"
      )

    assert {:ok, loaded} =
             Loader.load_active(runtime_scope, "organization_catalog", "production",
               rollout_scope: "default"
             )

    assert loaded.assignment.id == assignment.id
    assert loaded.workflow_version.public_id == version.public_id
  end

  test "organization loader keeps knowledge-scope tenants in runtime scope only" do
    organization = organization_fixture()
    member_tenant = tenant_fixture()
    outside_tenant = tenant_fixture()
    organization_tenant_fixture(organization, member_tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_tenant.id)

    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)
    assert runtime_scope.allowed_tenant_ids == [member_tenant.id]

    workflow = organization_workflow_fixture(organization)

    version =
      workflow_version_fixture(organization, workflow, runtime_safe_version_attrs(workflow))

    _assignment = assignment_fixture(runtime_scope, version, "organization_catalog")

    assert {:ok, loaded} =
             Loader.load_active(runtime_scope, "organization_catalog", "development")

    context_policy = loaded.compiled_workflow.context_policy
    assert context_policy["organization_scope"]["mode"] == "explicit_knowledge_scope_only"
    assert context_policy["organization_scope"]["scope_source"] == "trusted_runtime_scope"
    refute deep_has_key?(context_policy, "allowed_tenant_ids")
    refute inspect(context_policy) =~ member_tenant.public_id
    refute inspect(context_policy) =~ outside_tenant.public_id
  end

  test "missing and cross-owner assignments return generic not found" do
    runtime_scope = tenant_runtime_scope_fixture()
    other_runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(other_runtime_scope)

    version =
      workflow_version_fixture(
        other_runtime_scope,
        workflow,
        runtime_safe_version_attrs(workflow)
      )

    _assignment = assignment_fixture(other_runtime_scope, version, "storefront")

    assert Loader.load_active(runtime_scope, "storefront", "development") ==
             {:error, :not_found}
  end

  test "organization runtime scope cannot load another organization's assignment" do
    organization = organization_fixture()
    other_organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    other_runtime_scope = organization_runtime_scope_fixture(other_organization)
    workflow = organization_workflow_fixture(other_organization)

    version =
      workflow_version_fixture(
        other_organization,
        workflow,
        runtime_safe_version_attrs(workflow)
      )

    _assignment = assignment_fixture(other_runtime_scope, version, "organization_catalog")

    assert Loader.load_active(runtime_scope, "organization_catalog", "development") ==
             {:error, :not_found}
  end

  test "loader preserves tenant and organization surface rules" do
    tenant_scope = tenant_runtime_scope_fixture()
    organization_scope = organization_runtime_scope_fixture()

    assert Loader.load_active(tenant_scope, "organization_catalog", "development") ==
             {:error, :unsupported_surface}

    assert Loader.load_active(organization_scope, "storefront", "development") ==
             {:error, :unsupported_surface}
  end

  test "invalid active versions fail before compile" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    version =
      workflow_version_fixture(runtime_scope, workflow, runtime_safe_version_attrs(workflow))

    _assignment = assignment_fixture(runtime_scope, version, "storefront")

    version
    |> Ecto.Changeset.change(validation_status: "invalid")
    |> Repo.update!()

    assert Loader.load_active(runtime_scope, "storefront", "development") ==
             {:error, :invalid_version}
  end

  test "example-only assigned artifacts are rejected by the runtime compiler" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)
    _assignment = legacy_assignment_fixture(runtime_scope, version, "storefront")

    assert {:error, %CompileError{} = error} =
             Loader.load_active(runtime_scope, "storefront", "development")

    assert Enum.any?(error.issues, &(&1.code == "example_runtime_artifact"))
  end

  test "assigned artifacts missing context policy are rejected by the runtime compiler" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    version =
      workflow_version_fixture(runtime_scope, workflow, runtime_safe_version_attrs(workflow))

    version
    |> Ecto.Changeset.change(
      compiled_workflow_json: Map.delete(version.compiled_workflow_json, "context_policy")
    )
    |> Repo.update!()

    _assignment = legacy_assignment_fixture(runtime_scope, version, "storefront")

    assert {:error, %CompileError{} = error} =
             Loader.load_active(runtime_scope, "storefront", "development")

    assert Enum.any?(error.issues, &(&1.code == "invalid_context_policy"))
  end

  test "compiled workflow key must match resolved immutable workflow" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    compiled =
      runtime_safe_compiled_workflow_fixture(%{
        "workflow_version" => %{"workflow_key" => "different_workflow"}
      })

    manifest = compiled["source_manifest"]
    compiler = compiled["compiler"]

    version =
      workflow_version_fixture(
        runtime_scope,
        workflow,
        valid_version_attrs(workflow,
          compiled_workflow_json: compiled,
          source_manifest: manifest,
          graph_hash: manifest["graph_hash"],
          sidecar_hash: manifest["sidecar_hash"],
          compiled_hash: manifest["compiled_hash"],
          hash_status: manifest["hash_status"],
          compiler_name: compiler["name"],
          compiler_version: compiler["version"],
          compiler_contract_version: compiler["contract_version"]
        )
      )

    _assignment = assignment_fixture(runtime_scope, version, "storefront")

    assert Loader.load_active(runtime_scope, "storefront", "development") ==
             {:error, :invalid_runtime_assignment}
  end

  test "safe trace metadata is suitable for workflow step and attempt metadata" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)

    version =
      workflow_version_fixture(runtime_scope, workflow, runtime_safe_version_attrs(workflow))

    _assignment = assignment_fixture(runtime_scope, version, "storefront")

    assert {:ok, loaded} = Loader.load_active(runtime_scope, "storefront", "development")

    assert {:ok, result} =
             Runtime.run_planned_tool_answer_shadow(loaded.compiled_workflow,
               planner_decisions: %{
                 "planner_initial" => %{
                   "turn_action" => "answer_now",
                   "simple_answer_safe" => true,
                   "raw_prompt" => "private"
                 }
               }
             )

    metadata =
      %{"workflow_phase" => "planner"}
      |> Trace.put_workflow_metadata(result.trace, loaded)

    runtime_metadata = metadata["agentic_workflow_runtime"]

    assert metadata["workflow_phase"] == "planner"
    assert runtime_metadata["workflow_version_public_id"] == version.public_id
    assert runtime_metadata["workflow_key"] == workflow.key
    assert runtime_metadata["compiled_hash"] == version.compiled_hash
    assert "planner_initial" in runtime_metadata["selected_node_ids"]
    assert "respond" in runtime_metadata["selected_node_ids"]
    assert "edge.planner_initial.fast_response" in runtime_metadata["selected_edge_ids"]
    assert runtime_metadata["terminal_status"] == "respond"
    assert runtime_metadata["terminal_node_id"] == "respond"
    assert is_map(runtime_metadata["loop_counts"])
    refute inspect(metadata) =~ "private"
  end

  defp deep_has_key?(%{} = map, key) do
    Enum.any?(map, fn
      {^key, _value} -> true
      {_key, value} -> deep_has_key?(value, key)
    end)
  end

  defp deep_has_key?(values, key) when is_list(values),
    do: Enum.any?(values, &deep_has_key?(&1, key))

  defp deep_has_key?(_value, _key), do: false
end
