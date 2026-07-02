defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidatorTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport

  test "builds deterministic validation report counts" do
    report =
      ValidationReport.build(
        "planned_tool_answer",
        source_bundle_metadata(),
        [%{code: "invalid_context_mapping", source: "compiled", path: "#/context_mappings/0"}]
      )

    assert report["valid"] == false
    assert report["summary"]["error_count"] == 1
    assert report["summary"]["warning_count"] == 0
    assert report["summary"]["info_count"] == 0
    assert [%{"code" => "invalid_context_mapping", "blocking" => true}] = report["errors"]
  end

  test "builds safe tool authorization issue locations" do
    report =
      ValidationReport.build(
        "planned_tool_answer",
        source_bundle_metadata(),
        [
          %{
            code: "unauthorized_tool_call",
            tool_grant_ref: "grant.storefront_catalog_read_only",
            tool_name: "checkout",
            side_effect_class: "destructive",
            approval_required: true,
            tool_authorization_status: "blocked"
          }
        ]
      )

    assert [%{"location" => location}] = report["errors"]
    assert location["tool_grant_ref"] == "grant.storefront_catalog_read_only"
    assert location["tool_name"] == "checkout"
    assert location["side_effect_class"] == "destructive"
    assert location["approval_required"] == true
    assert location["tool_authorization_status"] == "blocked"
    refute inspect(report) =~ "tool_args"
  end

  test "validates canonical planned_tool_answer source bundle" do
    assert {:ok, report} = SourceBundleValidator.validate(canonical_source_bundle())

    assert report["valid"] == true
    assert report["summary"]["error_count"] == 0
    assert [%{"code" => "source_bundle_valid"}] = report["infos"]

    assert %{schema_refs: %{"items" => [planner_ref, answer_ref]}} =
             SourceBundleValidator.validate_result(canonical_source_bundle())

    assert planner_ref["name"] == "assistant_turn_plan"
    assert answer_ref["name"] == "assistant_answer"
    assert planner_ref["hash"] =~ ~r/^[a-f0-9]{64}$/
    assert answer_ref["hash"] =~ ~r/^[a-f0-9]{64}$/

    assert %{tool_grant_refs: %{"items" => [grant_ref]}} =
             SourceBundleValidator.validate_result(canonical_source_bundle())

    assert grant_ref["id"] == "grant.storefront_catalog_read_only"

    assert Enum.map(grant_ref["tools"], & &1["name"]) == [
             "search_catalog",
             "search_products",
             "get_product_context",
             "get_live_facts"
           ]

    assert %{context_memory_policy: context_memory_policy} =
             SourceBundleValidator.validate_result(canonical_source_bundle())

    assert context_memory_policy["context_policy_ref"] == "policy.context.storefront_context_v1"
    assert context_memory_policy["prompt_content_visibility"] == "metadata_only"
    assert context_memory_policy["agent_memory"]["write_executable"] == false
    assert context_memory_policy["retrieval"]["top_k"] == 5
    assert context_memory_policy["organization_scope"]["allow_artifact_tenant_ids"] == false
  end

  test "detects unknown tool grant refs" do
    bundle =
      canonical_source_bundle()
      |> put_in(
        ["sidecar_json", "agents", Access.at(1), "tool_grant_ref"],
        "grant.unknown_read_only"
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unknown_tool_grant_ref"))
  end

  test "detects unknown tool refs" do
    bundle =
      canonical_source_bundle()
      |> update_in(["sidecar_json", "tool_grants", Access.at(0), "tools"], fn tools ->
        [
          %{
            "name" => "checkout",
            "schema_version" => "checkout_v1",
            "schema_hash" => String.duplicate("a", 64),
            "source" => "AgenticAssistantPlatformVe.LLM.Tools"
          }
          | tools
        ]
      end)

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unknown_tool_ref"))
    refute inspect(report) =~ "tool_args"
  end

  test "detects missing compiled schema refs" do
    bundle =
      canonical_source_bundle()
      |> update_compiled_node("planner_initial", &Map.delete(&1, "schema_ref"))

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert report["valid"] == false
    assert Enum.any?(report["errors"], &(&1["code"] == "schema_ref_not_found"))
  end

  test "detects invalid edge predicates" do
    bundle =
      canonical_source_bundle()
      |> update_in(
        ["compiled_workflow_json", "edges"],
        fn edges ->
          Enum.map(edges, fn
            %{"id" => "edge.planner_initial.clarify", "condition" => condition} = edge ->
              put_in(edge, ["condition"], Map.put(condition, "value", "delete_order"))

            edge ->
              edge
          end)
        end
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "invalid_predicate_value"))
  end

  test "detects invalid context mappings" do
    bundle =
      canonical_source_bundle()
      |> update_in(
        ["compiled_workflow_json", "context_mappings"],
        fn [mapping | rest] ->
          [Map.put(mapping, "from", "planner_initial.output.unknown") | rest]
        end
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "invalid_context_mapping"))
  end

  test "detects unsafe schema metadata without echoing unsafe values" do
    bundle =
      canonical_source_bundle()
      |> put_in(["sidecar_json", "schema_definitions", Access.at(0), "raw_prompt"], "private")

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_schema_metadata"))
    refute inspect(report) =~ "private"
  end

  test "detects unsafe context policy metadata without echoing unsafe values" do
    bundle =
      canonical_source_bundle()
      |> put_in(["sidecar_json", "policies", "context", "raw_prompt"], "private")

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_context_policy"))
    refute inspect(report) =~ "private"
  end

  test "detects artifact-provided retrieval scope expansion" do
    bundle =
      canonical_source_bundle()
      |> put_in(["compiled_workflow_json", "context_policy", "retrieval", "allowed_tenant_ids"], [
        1,
        2
      ])

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "retrieval_scope_expansion_forbidden"))
  end

  test "detects prompt-content visibility expansion" do
    bundle =
      canonical_source_bundle()
      |> put_in(
        ["compiled_workflow_json", "context_policy", "prompt_content_visibility"],
        "prompt_bodies"
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "invalid_context_policy"))
  end

  test "detects retrieval top-k above the contract cap" do
    bundle =
      canonical_source_bundle()
      |> put_in(["compiled_workflow_json", "context_policy", "retrieval", "top_k"], 20)

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "invalid_retrieval_policy"))
  end

  test "detects executable memory writes" do
    bundle =
      canonical_source_bundle()
      |> put_in(
        ["compiled_workflow_json", "context_policy", "agent_memory", "write_executable"],
        true
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "memory_write_not_executable"))
  end

  test "detects unknown eval suite refs" do
    bundle =
      canonical_source_bundle()
      |> put_in(["sidecar_json", "policies", "eval_gate", "suite_ref"], "workflow_eval.unknown")

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unknown_eval_suite_ref"))
  end

  test "detects unsupported eval runners" do
    bundle =
      canonical_source_bundle()
      |> put_in(["compiled_workflow_json", "eval_gate_policy", "runner"], "live_provider")

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unsupported_eval_runner"))
  end

  test "detects unsafe rollout and kill-switch metadata" do
    bundle =
      canonical_source_bundle()
      |> put_in(
        ["sidecar_json", "policies", "eval_gate", "rollout_gate", "token"],
        "aapv_int_private_token"
      )
      |> put_in(
        ["compiled_workflow_json", "eval_gate_policy", "kill_switch", "raw_prompt"],
        "private"
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_schema_metadata"))
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_rollout_gate_metadata"))
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_kill_switch_metadata"))
    refute inspect(report) =~ "aapv_int_private_token"
    refute inspect(report) =~ "private"
  end

  test "detects unsafe manifest projection fields" do
    bundle =
      canonical_source_bundle()
      |> update_in(
        ["compiled_workflow_json", "context_policy", "manifest_projection", "include"],
        &["prompt_bodies" | &1]
      )

    assert {:error, report} = SourceBundleValidator.validate(bundle)
    assert Enum.any?(report["errors"], &(&1["code"] == "unsafe_manifest_projection"))
  end

  defp update_compiled_node(bundle, node_id, fun) do
    update_in(bundle, ["compiled_workflow_json", "nodes"], fn nodes ->
      Enum.map(nodes, fn
        %{"id" => ^node_id} = node -> fun.(node)
        node -> node
      end)
    end)
  end

  defp canonical_source_bundle do
    %{
      "workflow_key" => "planned_tool_answer",
      "mermaid_source" => fixture_text!("planned_tool_answer.mmd"),
      "sidecar_json" => fixture_json!("planned_tool_answer.sidecar.json"),
      "compiled_workflow_json" => fixture_json!("planned_tool_answer.compiled.example.json")
    }
  end

  defp source_bundle_metadata do
    %{
      "mermaid_path" => "docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd",
      "sidecar_path" => "docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json",
      "compiled_example_path" =>
        "docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json"
    }
  end

  defp fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  defp fixture_text!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
  end

  defp fixture_path("planned_tool_answer.mmd") do
    Path.expand(
      "../../../docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd",
      __DIR__
    )
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
