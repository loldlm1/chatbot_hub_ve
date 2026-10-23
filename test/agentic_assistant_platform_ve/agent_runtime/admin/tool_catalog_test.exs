defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ToolCatalogTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Content, ToolCatalog}

  test "discovery narrows fixed native tools and annotations grant no write authority" do
    tools = [
      tool(
        "get_resource",
        %{"id" => %{"type" => "string"}, "resource" => %{"type" => "string"}},
        ["resource", "id"]
      ),
      tool("delete_resource", %{}, [])
    ]

    assert {:ok, catalog} = ToolCatalog.from_manifest(%{"tools" => tools})
    assert Map.keys(catalog.schemas) == ["get_resource"]
    refute ToolCatalog.allowed?(catalog, "delete_resource", %{})

    refute ToolCatalog.allowed?(catalog, "get_resource", %{
             "resource" => "products",
             "id" => "prod_a",
             "url" => "https://attacker.test"
           })

    assert ToolCatalog.allowed?(catalog, "get_resource", %{
             "resource" => "products",
             "id" => "prod_a"
           })

    assert {:error, :invalid_tool_manifest} =
             ToolCatalog.from_manifest(%{"tools" => tools, "nextCursor" => "more"})
  end

  test "canonical schemas survive JSON key order and changed definitions change the manifest" do
    original = tool("describe_resource", %{"resource" => %{"type" => "string"}}, [])
    assert {:ok, a} = ToolCatalog.from_manifest(%{"tools" => [original]})

    assert {:ok, b} =
             ToolCatalog.from_manifest(%{
               "tools" => [original |> Jason.encode!() |> Jason.decode!()]
             })

    assert a.digest == b.digest
    changed = put_in(original, ["inputSchema", "properties", "resource", "maxLength"], 10)
    assert {:ok, c} = ToolCatalog.from_manifest(%{"tools" => [changed]})
    refute a.digest == c.digest
  end

  test "tool content is scrubbed before graph persistence without changing false, zero or null" do
    content = %{
      "access_token" => "private-value",
      "reasoning" => "hidden",
      "nested" => %{
        "secret" => "credential",
        "enabled" => false,
        "price" => 0,
        "value" => nil
      },
      "note" => "Bearer abcdefghijklmnop",
      "echo" => "server-private-integration-token"
    }

    safe = Content.scrub(content, ["server-private-integration-token"])
    refute inspect(safe) =~ "private-value"
    refute inspect(safe) =~ "hidden"
    refute inspect(safe) =~ "credential"
    refute inspect(safe) =~ "abcdefghijklmnop"
    refute inspect(safe) =~ "server-private-integration-token"
    assert safe["nested"]["enabled"] == false
    assert safe["nested"]["price"] == 0
    assert Map.has_key?(safe["nested"], "value") and is_nil(safe["nested"]["value"])
  end

  test "a known credential crossing the truncation boundary leaves no partial prefix" do
    secret = "known-private-credential-with-a-long-value"
    input = String.duplicate("x", 15_990) <> secret
    safe = Content.scrub(input, [secret])
    refute safe =~ "known-priv"
  end

  test "reporting is read-only and bounded while native resource authority remains in Rails" do
    reporting =
      tool(
        "query_report",
        %{"metrics" => %{"type" => "array", "items" => %{"type" => "string"}}},
        ["metrics"]
      )

    assert {:ok, catalog} = ToolCatalog.from_manifest(%{"tools" => [reporting]})
    assert ToolCatalog.read?("query_report")

    assert ToolCatalog.allowed?(catalog, "query_report", %{
             "metrics" => ["orders"],
             "time_range" => %{"preset" => "last_30_days"}
           })

    refute ToolCatalog.allowed?(catalog, "query_report", %{
             "metrics" => ["orders"],
             "time_range" => %{"preset" => "last_1000_days"}
           })

    refute ToolCatalog.allowed?(catalog, "query_report", %{
             "metrics" => ["orders"],
             "time_range" => %{"from" => "2026-01-01", "to" => "2026-01-05"}
           })

    assert ToolCatalog.valid_arguments?("get_resource", %{
             "resource" => "customer_groups",
             "id" => "cgrp_test"
           })

    assert ToolCatalog.valid_arguments?("search_resources", %{
             "resource" => "products",
             "sort" => "-created_at,name"
           })

    refute ToolCatalog.read?("create_export")
    refute ToolCatalog.read?("describe_import_mapping")
  end

  test "schema digests preserve JSON types and malformed dates are a bounded denial" do
    a =
      tool(
        "describe_resource",
        %{"resource" => %{"type" => "string", "example" => %{"a" => 1}}},
        []
      )

    b = put_in(a, ["inputSchema", "properties", "resource", "example"], [["a", 1]])
    assert {:ok, first} = ToolCatalog.from_manifest(%{"tools" => [a]})
    assert {:ok, second} = ToolCatalog.from_manifest(%{"tools" => [b]})
    refute first.digest == second.digest

    refute ToolCatalog.valid_arguments?("query_report", %{
             "metrics" => ["orders"],
             "time_range" => %{"since" => 12, "until" => nil}
           })
  end

  defp tool(name, properties, required),
    do: %{
      "name" => name,
      "description" => "Untrusted description",
      "inputSchema" => %{"type" => "object", "properties" => properties, "required" => required},
      "annotations" => %{"readOnlyHint" => true}
    }
end
