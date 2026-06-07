defmodule ChatbotHubVe.AdminOperations.FiltersTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.AdminOperations.Filters
  alias ChatbotHubVe.AdminOperations.Filters.Cursor

  test "parses allowlisted filters and serializes only canonical query state" do
    assert {:ok, filters} =
             Filters.parse(%{
               "from" => "2026-05-01",
               "to" => "2026-05-31",
               "outcome" => "Recovered",
               "phase" => "tool_orchestrator",
               "route" => "openrouter:preferred",
               "model" => "openai/gpt-oss-120b",
               "diagnosis" => "provider_timeout",
               "sort" => "oldest",
               "page" => "3",
               "page_size" => "50",
               "evidence_level" => "diagnostics",
               "return_to" => "/admin/tenants/tenant_123?tab=activity",
               "untrusted" => "ignored"
             })

    assert filters.date_from == ~D[2026-05-01]
    assert filters.date_to == ~D[2026-05-31]
    assert filters.outcome == "recovered"
    assert filters.phase == "tool_orchestrator"
    assert filters.page == 3
    assert filters.page_size == 50

    params = Filters.to_query_params(filters)

    assert params["from"] == "2026-05-01"
    assert params["outcome"] == "recovered"
    assert params["return_to"] == "/admin/tenants/tenant_123?tab=activity"
    refute Map.has_key?(params, "untrusted")
  end

  test "returns field errors and safe defaults for malformed values" do
    assert {:error, filters, errors} =
             Filters.parse(%{
               "from" => "05/01/2026",
               "outcome" => "drop table",
               "route" => "openrouter\nforged",
               "page" => "-2",
               "page_size" => "5000",
               "evidence_level" => "full",
               "cursor" => String.duplicate("a", 300)
             })

    assert filters.date_from == nil
    assert filters.outcome == nil
    assert filters.route == nil
    assert filters.page == 1
    assert filters.page_size == 25
    assert filters.evidence_level == "summary"
    assert filters.cursor == nil

    assert Map.keys(errors) |> Enum.sort() ==
             [:cursor, :date_from, :evidence_level, :outcome, :page, :page_size, :route]
  end

  test "rejects inverted date ranges" do
    assert {:error, filters, %{date_to: [_message]}} =
             Filters.parse(%{"from" => "2026-05-31", "to" => "2026-05-01"})

    assert filters.date_from == ~D[2026-05-31]
    assert filters.date_to == ~D[2026-05-01]
  end

  test "cursor state round trips and resets offset pagination" do
    cursor = %Cursor{occurred_at: ~U[2026-06-07 12:30:00Z], id: 42}
    encoded = Filters.encode_cursor(cursor)

    assert {:ok, filters} =
             Filters.parse(%{"cursor" => encoded, "page" => "9", "page_size" => "10"})

    assert filters.cursor == cursor
    assert filters.page == 1
    assert Filters.to_query_params(filters)["cursor"] == encoded
  end

  test "rejects a cursor for non-chronological sorting" do
    encoded =
      Filters.encode_cursor(%Cursor{occurred_at: ~U[2026-06-07 12:30:00Z], id: 42})

    assert {:error, _filters, %{cursor: [_message]}} =
             Filters.parse(%{"cursor" => encoded, "sort" => "cost_desc"})
  end

  test "all clears optional filters but cannot clear required defaults" do
    assert {:ok, filters} = Filters.parse(%{"outcome" => " all "})
    assert filters.outcome == nil

    assert {:error, filters, errors} =
             Filters.parse(%{"sort" => "all", "evidence_level" => "ALL"})

    assert filters.sort == "recent"
    assert filters.evidence_level == "summary"
    assert Map.has_key?(errors, :sort)
    assert Map.has_key?(errors, :evidence_level)
  end

  test "return destinations cannot escape the admin route boundary" do
    for return_to <- [
          "https://attacker.example/admin",
          "//attacker.example/admin",
          "%2F%2Fattacker.example/admin",
          "/widget/v1/frame",
          "/admin/tenants#javascript:alert(1)",
          "/admin\\..\\widget"
        ] do
      assert {:error, filters, %{return_to: [_message]}} =
               Filters.parse(%{"return_to" => return_to})

      assert filters.return_to == nil
      refute Map.has_key?(Filters.to_query_params(filters), "return_to")
    end
  end
end
