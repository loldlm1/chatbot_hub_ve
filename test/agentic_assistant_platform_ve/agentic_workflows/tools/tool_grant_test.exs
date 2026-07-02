defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrantTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant

  test "normalizes the storefront catalog read-only grant" do
    assert {:ok, grant} = ToolGrant.normalize(storefront_grant())

    assert grant.id == "grant.storefront_catalog_read_only"
    assert grant.side_effect_class == "read_only"
    assert grant.approval_required == false

    assert Enum.map(grant.tools, & &1["name"]) == [
             "search_catalog",
             "search_products",
             "get_product_context",
             "get_live_facts"
           ]

    assert ArtifactSafety.safe?(ToolGrant.to_ref(grant))
  end

  test "rejects unknown tool refs without echoing unsafe fields" do
    attrs =
      update_in(storefront_grant(), ["tools"], fn tools ->
        [
          %{
            "name" => "checkout",
            "schema_version" => "checkout_v1",
            "schema_hash" => String.duplicate("a", 64),
            "source" => "AgenticAssistantPlatformVe.LLM.Tools",
            "tool_args" => %{"raw" => "private"}
          }
          | tools
        ]
      end)

    assert {:error, issues} = ToolGrant.normalize(attrs)
    assert Enum.any?(issues, &(&1.code == "unsafe_tool_grant_metadata"))
    assert Enum.any?(issues, &(&1.code == "unknown_tool_ref"))
    refute inspect(issues) =~ "private"
  end

  test "rejects schema hash mismatches" do
    attrs =
      update_in(storefront_grant(), ["tools"], fn [first | _rest] = tools ->
        bad_hash = Map.put(first, "schema_hash", String.duplicate("b", 64))
        [bad_hash | tools]
      end)

    assert {:error, issues} = ToolGrant.normalize(attrs)
    assert Enum.any?(issues, &(&1.code == "tool_schema_hash_mismatch"))
  end

  test "rejects duplicate tool names" do
    attrs =
      update_in(storefront_grant(), ["tools"], fn [first | _rest] = tools ->
        [first | tools]
      end)

    assert {:error, issues} = ToolGrant.normalize(attrs)
    assert Enum.any?(issues, &(&1.code == "invalid_tool_grant"))
  end

  test "requires approval for high-impact grants" do
    attrs =
      storefront_grant()
      |> Map.put("id", "grant.tenant_admin_write")
      |> Map.put("side_effect_class", "admin")
      |> Map.put("approval_required", false)

    assert {:error, issues} = ToolGrant.normalize(attrs)
    assert Enum.any?(issues, &(&1.code == "tool_approval_policy_required"))
    assert Enum.any?(issues, &(&1.code == "tool_side_effect_class_mismatch"))
  end

  defp storefront_grant do
    "planned_tool_answer.sidecar.json"
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
    |> get_in(["tool_grants"])
    |> List.first()
  end

  defp fixture_path(filename) do
    Path.expand("../../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
