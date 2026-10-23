defmodule AgenticAssistantPlatformVe.Usage.NativeEconomicsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Usage}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, TurnExecution}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement}
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures, as: Native

  setup do
    Native.enable()
    scope = scope_fixture()
    Native.connect(scope)
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "PRIVATE-TRANSCRIPT",
        client_turn_id: "native-economics-turn",
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, run.id)
    {:ok, _} = TurnExecution.start(lease)
    %{scope: scope, lease: lease, turn: turn}
  end

  test "all native callbacks group into one visible turn without fabricated phase or cost", f do
    send_call(f.lease, %{"input_tokens" => 5, "output_tokens" => 2})
    send_call(f.lease, %{"input_tokens" => 7, "output_tokens" => 3})
    {:ok, _} = TurnExecution.complete(f.lease, answer())

    Repo.update_all(
      from(d in AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch,
        where: d.run_id == ^f.lease.run_id
      ),
      set: [sent_at: DateTime.new!(Date.utc_today(), ~T[00:15:00.000000], "Etc/UTC")]
    )

    result = Usage.message_economics(f.scope, pricing: pricing())
    assert result.completed_message_count == 1
    assert result.incurred_message_count == 1
    assert result.provider_request_count == 2

    analytics =
      AgenticAssistantPlatformVe.Usage.Analytics.tenant(
        f.scope,
        AgenticAssistantPlatformVe.Usage.Analytics.Filters.default()
      )

    assert analytics.summary.dispatch_count == 2
    assert [%{date: day}] = analytics.trends
    assert day == Date.utc_today()
    assert result.averages.mean_input_tokens == 12
    assert result.averages.mean_output_tokens == 5
    assert result.estimated_cost_per_message_micros == 22
    assert is_nil(result.provider_actual_cost_per_message_micros)
    assert is_nil(result.historical_cost_per_message_micros)
    assert result.coverage.complete_usage_turns == 1
    assert result.coverage.settled_cost_turns == 0
    refute Map.has_key?(result, :compaction_request_count)
    refute inspect(result) =~ "PRIVATE-TRANSCRIPT"

    assert Usage.message_economics(scope_fixture(), pricing: pricing()).provider_request_count ==
             0
  end

  test "one missing provider usage makes the whole-turn estimate unavailable", f do
    send_call(f.lease, %{"input_tokens" => 5, "output_tokens" => 2})
    send_call(f.lease, %{})
    {:ok, _} = TurnExecution.complete(f.lease, answer())
    result = Usage.message_economics(f.scope, pricing: pricing())
    assert result.provider_request_count == 2
    assert result.coverage.complete_usage_turns == 0
    assert is_nil(result.averages.mean_input_tokens)
    assert is_nil(result.estimated_cost_per_message_micros)
    assert is_nil(result.tiers["Starter"].suggested_visible_message_allowance)
  end

  test "cancelled actual sends remain incurred work without becoming visible answers", f do
    send_call(f.lease, %{})

    {:ok, _} =
      AgenticAssistantPlatformVe.AgentRuntime.cancel({:tenant, f.scope.tenant_id}, f.lease.run_id)

    result = Usage.message_economics(f.scope, pricing: pricing())
    assert result.incurred_message_count == 1
    assert result.completed_message_count == 0
    assert result.provider_request_count == 1
  end

  test "missing scenario prices are unavailable and explicit manual zero stays zero" do
    missing = AgenticAssistantPlatformVe.Usage.Pricing.active_or_fallback("openai", "no-scenario")
    assert missing["source"] == "missing"
    assert is_nil(missing["input_micros_per_million"])

    assert AgenticAssistantPlatformVe.Usage.EconomicsCalculator.default_inputs(
             %{mean_input_tokens: nil, mean_output_tokens: nil},
             missing
           )["input_price_per_million"] == ""

    assert AgenticAssistantPlatformVe.Usage.EconomicsCalculator.calculate(%{
             "mean_input_tokens" => "1",
             "mean_output_tokens" => "1",
             "input_price_per_million" => "0",
             "output_price_per_million" => "0",
             "total_messages" => "1"
           }).expected_provider_cost_micros == 0
  end

  test "blank or invalid calculator observations and prices remain unavailable" do
    alias AgenticAssistantPlatformVe.Usage.EconomicsCalculator

    inputs =
      EconomicsCalculator.default_inputs(
        %{mean_input_tokens: nil, mean_output_tokens: nil},
        AgenticAssistantPlatformVe.Usage.Pricing.default_pricing()
      )

    assert inputs["mean_input_tokens"] == ""
    assert is_nil(EconomicsCalculator.calculate(inputs).expected_provider_cost_micros)

    assert is_nil(
             EconomicsCalculator.calculate(Map.put(inputs, "input_price_per_million", "bad")).cost_per_message_micros
           )
  end

  defp send_call(lease, usage) do
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    {:ok, _} = Router.start(permit, lease, "PRIVATE-REQUEST")
    {:ok, _} = Settlement.observe_usage(permit, usage)
    {:ok, _} = Settlement.close(permit, :completed)
  end

  defp answer,
    do:
      Jason.encode!(%{
        "answer_text" => "Hola",
        "card_mode" => "none",
        "selected_citation_keys" => []
      })

  defp pricing,
    do: %{
      "source" => "scenario",
      "provider" => "openai",
      "model" => "synthetic/memory",
      "input_micros_per_million" => 1_000_000,
      "output_micros_per_million" => 2_000_000
    }
end
