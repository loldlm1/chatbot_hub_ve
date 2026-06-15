defmodule AgenticAssistantPlatformVe.LLM.ProviderPacerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.ProviderPacer
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.Tenants.Scope

  test "reserves provider starts per tenant and route" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)
    route = route_fixture("openrouter", "openrouter/openai/gpt-oss-120b")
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
        metadata: %{"route_id" => "openrouter/openai/gpt-oss-120b"}
      })

    route = %{provider_name: "openrouter", model: "openai/gpt-oss-120b", request: request}
    opts = [provider_pacer_name: name, provider_min_gap_ms: 1_100]

    assert {:ok, %{"provider_pacing" => %{"key" => key}}, 0} =
             ProviderPacer.reserve(scope, route, opts)

    assert key =~ "openrouter/openai/gpt-oss-120b"
  end

  test "applies provider rate-limit cooldown after a 429 result" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)
    route = route_fixture("openrouter", "openrouter/openai/gpt-oss-120b")

    opts = [
      provider_pacer_name: name,
      provider_min_gap_ms: 1,
      provider_rate_limit_cooldown_ms: 250,
      provider_rate_limit_max_cooldown_ms: 1_000
    ]

    assert {:error, %Error{metadata: metadata}} =
             ProviderPacer.with_pacing(scope, route, opts, fn ->
               {:error, Error.rate_limited("Provider limited", %{})}
             end)

    assert metadata["provider_retry"]["cooldown_ms"] in 1..250
    assert metadata["provider_retry"]["source"] == "fallback"

    assert {:ok, %{"provider_pacing" => %{"wait_ms" => wait_ms}}, wait_ms} =
             ProviderPacer.reserve(scope, route, opts)

    assert wait_ms in 1..250
  end

  test "uses provider retry-after hints before fallback cooldown" do
    name = unique_name()
    start_supervised!({ProviderPacer, name: name})

    scope = scope_fixture(1)
    route = route_fixture("openrouter", "openrouter/openai/gpt-oss-120b")

    opts = [
      provider_pacer_name: name,
      provider_min_gap_ms: 1,
      provider_rate_limit_cooldown_ms: 250,
      provider_rate_limit_max_cooldown_ms: 2_000
    ]

    assert {:error, %Error{metadata: metadata}} =
             ProviderPacer.with_pacing(scope, route, opts, fn ->
               {:error,
                Error.rate_limited("Provider limited", %{
                  "provider_retry" => %{"retry_after_ms" => 1_500}
                })}
             end)

    assert metadata["provider_retry"]["cooldown_ms"] in 1_251..1_500
    assert metadata["provider_retry"]["retry_after_ms"] == 1_500
    assert metadata["provider_retry"]["source"] == "provider"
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
