defmodule AgenticAssistantPlatformVe.AgenticWorkflows.RetrievalPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.RetrievalPolicy

  test "normalizes canonical retrieval and organization policy" do
    policy = context_policy()

    assert {:ok, summary} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert summary["retrieval"]["scope"] == "owner_derived"
    assert summary["retrieval"]["scope_source"] == "trusted_runtime_scope"
    assert summary["retrieval"]["top_k"] == 5
    assert summary["retrieval"]["tool_scope_intersection"] == true
    assert summary["organization_scope"]["mode"] == "explicit_knowledge_scope_only"
    assert summary["organization_scope"]["allow_global_tenant_search"] == false
    assert ArtifactSafety.safe?(summary)
  end

  test "organization policy declares explicit knowledge scope without artifact tenants" do
    policy = context_policy()

    assert {:ok, summary} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert summary["organization_scope"]["mode"] == "explicit_knowledge_scope_only"
    assert summary["organization_scope"]["scope_source"] == "trusted_runtime_scope"
    refute Map.has_key?(summary["organization_scope"], "allowed_tenant_ids")
    refute Map.has_key?(summary["organization_scope"], "tenant_public_ids")
  end

  test "rejects top-k above the Phase 63 contract cap" do
    policy =
      context_policy()
      |> put_in(["retrieval", "top_k"], 20)

    assert {:error, issues} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert_issue(issues, "invalid_retrieval_policy", "#/context_policy/retrieval/top_k")
  end

  test "rejects artifact-provided allowed tenant ids" do
    policy =
      context_policy()
      |> put_in(["retrieval", "allowed_tenant_ids"], [1, 2])

    assert {:error, issues} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert_issue(
      issues,
      "retrieval_scope_expansion_forbidden",
      "#/context_policy/retrieval/allowed_tenant_ids"
    )
  end

  test "rejects organization global tenant search" do
    policy =
      context_policy()
      |> put_in(["organization_scope", "allow_global_tenant_search"], true)

    assert {:error, issues} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert_issue(
      issues,
      "retrieval_scope_expansion_forbidden",
      "#/context_policy/organization_scope/allow_global_tenant_search"
    )
  end

  test "rejects artifact-provided tenant public ids in organization policy" do
    policy =
      context_policy()
      |> put_in(["organization_scope", "tenant_public_ids"], ["tn_public"])

    assert {:error, issues} =
             RetrievalPolicy.normalize(policy["retrieval"], policy["organization_scope"])

    assert_issue(
      issues,
      "retrieval_scope_expansion_forbidden",
      "#/context_policy/organization_scope/tenant_public_ids"
    )
  end

  defp assert_issue(issues, code, path) do
    assert Enum.any?(issues, &(&1.code == code and &1.path == path)),
           "expected #{code} at #{path}, got: #{inspect(issues)}"
  end

  defp context_policy do
    fixture_json!("planned_tool_answer.sidecar.json")
    |> get_in(["policies", "context"])
  end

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
