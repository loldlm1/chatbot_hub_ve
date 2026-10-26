defmodule AgenticAssistantPlatformVe.Assistant.LiveAcceptanceTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.LiveAcceptance
  alias AgenticAssistantPlatformVe.{Providers, Tenants}

  test "live acceptance refuses ordinary tenants and API-key primaries without making requests" do
    scope = scope_fixture()
    assert {:error, :synthetic_qa_required} = LiveAcceptance.connections(scope)
    tenant = Tenants.get_tenant(scope.tenant_id)
    {:ok, _} = Tenants.update_tenant(tenant, %{settings: %{"backend_qa_id" => "synthetic-live"}})
    assert {:error, :oauth_required} = LiveAcceptance.connections(scope)

    {:ok, _} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-private"
      })

    assert {:error, :oauth_required} = LiveAcceptance.connections(scope)
  end

  test "disabled semantic mode and empty indexes cannot claim real semantic acceptance" do
    runtime = %{
      provider: :local,
      semantic_expected: false,
      serving_running: false,
      model: "local-hash",
      dimensions: 384
    }

    index = %{
      semantic_ready: true,
      active_product_count: 0,
      active_local_hash_chunks: 0,
      active_failed_chunks: 0,
      active_pending_chunks: 0
    }

    refute LiveAcceptance.semantic_ready?(runtime, index, [])

    real = %{
      runtime
      | provider: :bumblebee,
        semantic_expected: true,
        serving_running: true,
        model: "sentence-transformers/all-MiniLM-L6-v2"
    }

    refute LiveAcceptance.semantic_ready?(real, index, [])

    bad = [
      %{
        status: "active",
        embedding_status: "ready",
        embedding: nil,
        embedding_model: real.model,
        embedding_dimensions: 384
      }
    ]

    refute LiveAcceptance.semantic_ready?(real, %{index | active_product_count: 1}, bad)
  end

  test "handoff keys are verified against the exact tenant and scope before any subset runs" do
    scope = scope_fixture()
    foreign = scope_fixture()
    origin_fixture(scope, %{origin: "https://shop.example.com"})

    {:ok, key} =
      AgenticAssistantPlatformVe.ApiKeys.create_key(scope, "widget", %{
        name: "live QA",
        scopes: ["widget:chat"]
      })

    {:ok, other} =
      AgenticAssistantPlatformVe.ApiKeys.create_key(foreign, "widget", %{
        name: "foreign QA",
        scopes: ["widget:chat"]
      })

    handoff = %{
      "tenant_public_id" => scope.tenant_public_id,
      "origin" => "https://shop.example.com",
      "widget_token" => key.raw_token
    }

    assert :ok = LiveAcceptance.handoff(scope, handoff)

    assert {:error, :qa_handoff_scope_mismatch} =
             LiveAcceptance.handoff(scope, Map.delete(handoff, "widget_token"))

    assert {:error, :qa_handoff_scope_mismatch} =
             LiveAcceptance.handoff(scope, %{handoff | "widget_token" => other.raw_token})
  end

  test "live tool proof preserves the bootstrap's unknown full price and explicit false facts" do
    citation = %{
      "external_id" => "qa-linterna",
      "facts_source" => "catalog",
      "currency" => "USD",
      "price" => nil,
      "in_stock" => false,
      "purchasable" => false
    }

    tools =
      for name <- ~w(search_products read_product_facts),
          do: %{
            "type" => "tool.completed",
            "payload" => %{"name" => name, "status" => "completed"}
          }

    events = fn row ->
      tools ++ [%{"type" => "turn.completed", "payload" => %{"citations" => [row]}}]
    end

    assert LiveAcceptance.exact_tool_proof?(events.(citation))
    refute LiveAcceptance.exact_tool_proof?(events.(%{citation | "price" => "0.00"}))
    refute LiveAcceptance.exact_tool_proof?(events.(Map.delete(citation, "price")))
    refute LiveAcceptance.exact_tool_proof?(events.(%{citation | "in_stock" => nil}))
    refute LiveAcceptance.exact_tool_proof?(events.(%{citation | "facts_source" => "live_facts"}))
    refute LiveAcceptance.exact_tool_proof?(tl(events.(citation)))
  end

  test "ordinary tests exclude live credit and downloads" do
    assert :live in Keyword.keys(ExUnit.configuration()[:exclude])
  end

  test "an unrelated failed HTTP call cannot stand in for a disabled fallback proof" do
    events = [%{"type" => "turn.failed", "payload" => %{"reason" => "provider_unavailable"}}]
    turn = %{status: "failed", error_type: "provider_unavailable"}

    attempts = [
      %{
        provider: "openai_codex",
        status: "failed",
        reason: "provider_unavailable",
        dispatched_at: nil
      }
    ]

    assert LiveAcceptance.disabled_fallback_proof?(events, turn, attempts, true, 0, 0)
    refute LiveAcceptance.disabled_fallback_proof?([], turn, attempts, true, 0, 0)
    refute LiveAcceptance.disabled_fallback_proof?(events, turn, attempts, false, 0, 0)
    refute LiveAcceptance.disabled_fallback_proof?(events, turn, attempts, true, 0, 1)

    refute LiveAcceptance.disabled_fallback_proof?(
             events,
             %{turn | error_type: "forbidden"},
             attempts,
             true,
             0,
             0
           )
  end
end
