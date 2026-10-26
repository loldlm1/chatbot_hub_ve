defmodule AgenticAssistantPlatformVe.Providers.CooldownTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.Providers.{Cooldown, Model}

  setup do
    clock = start_supervised!({Agent, fn -> 0 end})

    server =
      start_supervised!(
        {Cooldown, name: nil, clock: fn -> Agent.get(clock, & &1) end, min_gap_ms: 25}
      )

    model = %Model{tenant_id: 1, connection_id: "one", provider: :openrouter, model: "fixture"}
    %{clock: clock, opts: [name: server], model: model}
  end

  test "pacing reservations are shared per tenant connection", ctx do
    assert {:ok, 0} = Cooldown.reserve(ctx.model, ctx.opts)
    assert {:ok, 25} = Cooldown.reserve(ctx.model, ctx.opts)
    assert {:ok, 50} = Cooldown.reserve(ctx.model, ctx.opts)
    assert {:ok, 0} = Cooldown.reserve(%{ctx.model | connection_id: "two"}, ctx.opts)
    assert {:ok, 0} = Cooldown.reserve(%{ctx.model | tenant_id: 2}, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 100 end)
    assert {:ok, 0} = Cooldown.reserve(ctx.model, ctx.opts)
  end

  test "rate-limit cooldown uses bounded Retry-After and never shortens existing cooldown", ctx do
    :ok = Cooldown.rate_limited(ctx.model, 10_000, ctx.opts)
    assert {:error, :provider_cooldown} = Cooldown.reserve(ctx.model, ctx.opts)
    :ok = Cooldown.rate_limited(ctx.model, 2_000, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 9_999 end)
    assert {:error, :provider_cooldown} = Cooldown.reserve(ctx.model, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 10_000 end)
    assert {:ok, 0} = Cooldown.reserve(ctx.model, ctx.opts)
    :ok = Cooldown.rate_limited(ctx.model, 900_000, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 130_000 end)
    assert {:ok, 0} = Cooldown.reserve(ctx.model, ctx.opts)
  end

  test "missing Retry-After retains the configured default", ctx do
    :ok = Cooldown.rate_limited(ctx.model, nil, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 29_999 end)
    assert {:error, :provider_cooldown} = Cooldown.reserve(ctx.model, ctx.opts)
    Agent.update(ctx.clock, fn _ -> 30_000 end)
    assert {:ok, 0} = Cooldown.reserve(ctx.model, ctx.opts)
  end

  test "Retry-After parsing accepts bounded seconds and HTTP dates only" do
    now = ~U[2026-10-25 00:00:00Z]
    assert Cooldown.retry_after(%{"retry-after" => ["2"]}, now) == 2_000
    assert Cooldown.retry_after([{"retry-after", "9999999"}], now) == 120_000
    assert Cooldown.retry_after([{"retry-after", "Sun, 25 Oct 2026 00:00:03 GMT"}], now) == 3_000
    assert Cooldown.retry_after([{"retry-after", "synthetic-private-error"}], now) == nil
    assert Cooldown.retry_after(%{}, now) == nil
    assert Cooldown.retry_after(%{"retry-after" => ["-1"]}, now) == nil
  end
end
