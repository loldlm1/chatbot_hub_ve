defmodule AgenticAssistantPlatformVe.AdminOperations.AttemptComparisonTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.AttemptComparison
  alias AgenticAssistantPlatformVe.AdminOperations.ReturnPath

  test "normalizes selection to available positive ids and caps it at three" do
    workspace = %{
      timeline:
        Enum.map(1..5, fn id ->
          %{
            attempt_id: id,
            phase: "answer",
            route_id: "route-#{id}",
            provider: "provider",
            model: "model",
            status: "failed",
            wall_elapsed_ms: id * 10,
            provider_elapsed_ms: id * 8,
            latency_ms: id * 10,
            tokens: id,
            estimated_cost_micros: id,
            diagnosis: nil
          }
        end)
    }

    comparison = AttemptComparison.from_turn(workspace, "1,2,3,4,-1,unsafe")

    assert comparison.selected_ids == [1, 2, 3]
    assert Enum.map(comparison.selected, & &1.id) == [1, 2, 3]
    assert {:error, :selection_limit} = AttemptComparison.toggle(comparison, 4)
    assert {:ok, [1, 3]} = AttemptComparison.toggle(comparison, 2)
  end

  test "return paths permit only allowlisted internal destinations" do
    tenant_id = 42
    audit = %{session: %{id: "chat_session_public"}}

    safe =
      "/admin/tenants/42/turns/turn_public?return_to=%2Fadmin%2Ftenants%2F42%2Fconversations"

    assert ReturnPath.attempt(tenant_id, audit, safe) == safe

    assert ReturnPath.attempt(tenant_id, audit, "https://evil.example.test") ==
             "/admin/tenants/42/conversations/chat_session_public"

    assert ReturnPath.attempt(tenant_id, audit, "//evil.example.test/admin") ==
             "/admin/tenants/42/conversations/chat_session_public"

    assert ReturnPath.attempt(
             tenant_id,
             audit,
             "/admin/tenants/420/turns/cross-tenant"
           ) == "/admin/tenants/42/conversations/chat_session_public"
  end
end
