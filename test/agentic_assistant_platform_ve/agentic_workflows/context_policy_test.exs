defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy

  test "normalizes canonical Phase 63 policy into a safe summary" do
    assert {summary, []} = ContextPolicy.normalize_bundle(sidecar(), compiled())

    assert summary["context_policy_ref"] == "policy.context.storefront_context_v1"
    assert summary["prompt_content_visibility"] == "metadata_only"
    assert summary["agent_memory"]["write_executable"] == false
    assert summary["retrieval"]["scope_source"] == "trusted_runtime_scope"
    assert summary["retrieval"]["top_k"] == 5
    assert summary["organization_scope"]["allow_artifact_tenant_ids"] == false
    assert summary["manifest_projection"]["id"] == "projection.context.safe_manifest_v1"
    assert ArtifactSafety.safe?(summary)
  end

  test "tenant storefront policy is owner-derived and carries no tenant allowlist" do
    assert {summary, []} = ContextPolicy.normalize_bundle(sidecar(), compiled())

    assert summary["retrieval"]["scope"] == "owner_derived"
    assert summary["retrieval"]["scope_source"] == "trusted_runtime_scope"
    assert summary["organization_scope"]["allow_artifact_tenant_ids"] == false
    assert summary["organization_scope"]["allow_global_tenant_search"] == false
    refute deep_has_key?(summary, "allowed_tenant_ids")
    refute deep_has_key?(summary, "tenant_ids")
    refute deep_has_key?(summary, "tenant_public_ids")
  end

  test "rejects non metadata-only prompt visibility" do
    compiled =
      compiled()
      |> put_in(["context_policy", "prompt_content_visibility"], "prompt_bodies")

    assert {%{}, issues} = ContextPolicy.normalize_bundle(sidecar(), compiled)
    assert_issue(issues, "invalid_context_policy", "#/context_policy/prompt_content_visibility")
  end

  test "rejects unsafe policy payloads without echoing values" do
    sidecar =
      sidecar()
      |> put_in(["policies", "context", "raw_prompt"], "private prompt")

    assert {%{}, issues} = ContextPolicy.normalize_bundle(sidecar, compiled())
    assert Enum.any?(issues, &(&1.code == "unsafe_context_policy"))
    refute inspect(issues) =~ "private prompt"
  end

  test "rejects context operation policy refs that do not resolve" do
    compiled = compiled()
    assemble_index = Enum.find_index(compiled["nodes"], &(&1["id"] == "assemble_context"))

    compiled =
      compiled
      |> update_in(["nodes"], fn nodes ->
        Enum.map(nodes, fn
          %{"id" => "assemble_context"} = node ->
            Map.put(node, "policy_ref", "policy.context.unknown")

          node ->
            node
        end)
      end)

    assert {%{}, issues} = ContextPolicy.normalize_bundle(sidecar(), compiled)
    assert_issue(issues, "context_policy_ref_not_found", "#/nodes/#{assemble_index}/policy_ref")
  end

  defp assert_issue(issues, code, path) do
    assert Enum.any?(issues, &(&1.code == code and &1.path == path)),
           "expected #{code} at #{path}, got: #{inspect(issues)}"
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

  defp sidecar, do: fixture_json!("planned_tool_answer.sidecar.json")
  defp compiled, do: fixture_json!("planned_tool_answer.compiled.example.json")

  defp fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
