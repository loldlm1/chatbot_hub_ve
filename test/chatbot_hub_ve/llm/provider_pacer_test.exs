defmodule ChatbotHubVe.LLM.ProviderPacerTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.ProviderPacer
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.Tenants.Scope

  test "reserves provider starts per tenant and route" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)
    route = route_fixture("cerebras", "cerebras/gpt-oss-120b")
    opts = [provider_pacer_name: name, provider_min_gap_ms: 1_100]

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => 0}}, 0} =
             ProviderPacer.reserve(scope, route, opts)

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => wait_ms}}, wait_ms} =
             ProviderPacer.reserve(scope, route, opts)

    assert wait_ms in 1..1_100

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => 0}}, 0} =
             ProviderPacer.reserve(scope_fixture(2), route, opts)
  end

  test "can be disabled per call" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)
    route = route_fixture("openrouter", "openrouter/openai/gpt-oss-120b")

    opts = [
      provider_pacer_name: name,
      provider_min_gap_ms: 1_100,
      provider_pacing: false
    ]

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => 0, "min_gap_ms" => 0}}, 0} =
             ProviderPacer.reserve(scope, route, opts)

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => 0, "min_gap_ms" => 0}}, 0} =
             ProviderPacer.reserve(scope, route, opts)
  end

  test "builds pacing keys from real LLM request structs" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)

    request =
      Request.new!(scope, %{
        session_public_id: "chat_sess_test",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{"route_id" => "cerebras/gpt-oss-120b"}
      })

    route = %{provider_name: "cerebras", model: "gpt-oss-120b", request: request}
    opts = [provider_pacer_name: name, provider_min_gap_ms: 1_100]

    assert {:ok, %{"provider_pacing" => %{"key" => key}}, 0} =
             ProviderPacer.reserve(scope, route, opts)

    assert key =~ "cerebras/gpt-oss-120b"
  end

  defp route_fixture(provider, route_id) do
    %{
      provider_name: provider,
      model: route_id,
      request: %{metadata: %{"route_id" => route_id}}
    }
  end

  defp scope_fixture(tenant_id) do
    %Scope{
      tenant_id: tenant_id,
      tenant_public_id: "tenant_#{tenant_id}",
      status: "active",
      tier: "starter"
    }
  end

  defp unique_name do
    :"provider_pacer_test_#{System.unique_integer([:positive])}"
  end
end
