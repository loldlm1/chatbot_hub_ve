defmodule AgenticAssistantPlatformVe.AdminOperations.FiltersTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.AdminOperations.Filters.Cursor

  test "parses allowlisted filters and serializes only canonical query state" do
    assert {:ok, filters} =
             Filters.parse(%{
               "from" => "2026-05-01",
               "to" => "2026-05-31",
               "id" => "chat_sess_abc123",
               "status" => "closed",
               "outcome" => "Recovered",
               "phase" => "tool_orchestrator",
               "route" => "openrouter:preferred",
               "model" => "openai/gpt-oss-120b",
               "diagnosis" => "provider_timeout",
               "min_tokens" => "100",
               "max_tokens" => "500",
               "min_cost_micros" => "10",
               "max_cost_micros" => "900",
               "sort" => "oldest",
               "page" => "3",
               "page_size" => "50",
               "evidence_level" => "diagnostics",
               "return_to" => "/admin/tenants/tenant_123?tab=activity",
               "untrusted" => "ignored"
             })

    assert filters.date_from == ~D[2026-05-01]
    assert filters.date_to == ~D[2026-05-31]
    assert filters.session_public_id == "chat_sess_abc123"
    assert filters.session_status == "closed"
    assert filters.outcome == "recovered"
    assert filters.phase == "tool_orchestrator"
    assert filters.page == 3
    assert filters.page_size == 50
    assert filters.min_tokens == 100
    assert filters.max_cost_micros == 900

    params = Filters.to_query_params(filters)

    assert params["from"] == "2026-05-01"
    assert params["id"] == "chat_sess_abc123"
    assert params["status"] == "closed"
    assert params["outcome"] == "recovered"
    assert params["min_tokens"] == "100"
    assert params["max_cost_micros"] == "900"
    assert params["return_to"] == "/admin/tenants/tenant_123?tab=activity"
    refute Map.has_key?(params, "untrusted")
  end

  test "returns field errors and safe defaults for malformed values" do
    assert {:error, filters, errors} =
             Filters.parse(%{
               "from" => "05/01/2026",
               "id" => "../../private",
               "status" => "destroyed",
               "outcome" => "drop table",
               "route" => "openrouter\nforged",
               "page" => "-2",
               "page_size" => "5000",
               "min_tokens" => "-1",
               "max_cost_micros" => "1000000001",
               "evidence_level" => "full",
               "cursor" => String.duplicate("a", 300)
             })

    assert filters.date_from == nil
    assert filters.session_public_id == nil
    assert filters.session_status == nil
    assert filters.outcome == nil
    assert filters.route == nil
    assert filters.page == 1
    assert filters.page_size == 25
    assert filters.min_tokens == nil
    assert filters.max_cost_micros == nil
    assert filters.evidence_level == "summary"
    assert filters.cursor == nil

    assert Map.keys(errors) |> Enum.sort() ==
             [
               :cursor,
               :date_from,
               :evidence_level,
               :max_cost_micros,
               :min_tokens,
               :outcome,
               :page,
               :page_size,
               :route,
               :session_public_id,
               :session_status
             ]
  end

  test "rejects inverted date ranges" do
    assert {:error, filters, %{date_to: [_message]}} =
             Filters.parse(%{"from" => "2026-05-31", "to" => "2026-05-01"})

    assert filters.date_from == ~D[2026-05-31]
    assert filters.date_to == ~D[2026-05-01]
  end

  test "rejects inverted token and cost ranges" do
    assert {:error, filters, errors} =
             Filters.parse(%{
               "min_tokens" => "500",
               "max_tokens" => "100",
               "min_cost_micros" => "900",
               "max_cost_micros" => "10"
             })

    assert filters.min_tokens == 500
    assert filters.max_tokens == 100
    assert filters.min_cost_micros == 900
    assert filters.max_cost_micros == 10
    assert Map.has_key?(errors, :max_tokens)
    assert Map.has_key?(errors, :max_cost_micros)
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
