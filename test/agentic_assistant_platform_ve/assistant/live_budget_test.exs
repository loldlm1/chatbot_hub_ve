defmodule AgenticAssistantPlatformVe.Assistant.LiveBudgetTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.{Audit, LiveBudget, RequestAccounting}
  alias AgenticAssistantPlatformVe.Providers.Model

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openrouter,
      model: "qwen/qwen3-30b-a3b-instruct-2507"
    }

    %{scope: scope, model: model, acceptance: "qa_live_#{System.unique_integer([:positive])}"}
  end

  test "policy identity survives independent VM atom loading orders" do
    keys =
      ~w(only allow_fallbacks require_parameters max_price prompt completion request include openrouter_provider openrouter_usage)

    hashes =
      for order <- [keys, Enum.reverse(keys)] do
        # Dynamic apply keeps the target unloaded until the deliberately different atom orders exist.
        script =
          "Enum.each(#{inspect(order)}, &String.to_atom/1); m=Module.concat([\"AgenticAssistantPlatformVe\", \"Assistant\", \"LiveBudget\"]); IO.puts(apply(m, :policy_hash, []))"

        {output, 0} =
          System.cmd(
            System.find_executable("elixir"),
            ["-pa", Path.dirname(:code.which(LiveBudget)), "-e", script],
            env: [{"ERL_FLAGS", "+S 2:2"}],
            stderr_to_stdout: true
          )

        String.trim(output)
      end

    assert [hash, hash] = hashes
  end

  test "restart preserves commitments, immutable identity and a hard cumulative ceiling", ctx do
    assert {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance, limit: "0.20")

    for purpose <- [:answer, :summary] do
      request = request(ctx, purpose)
      assert :ok = RequestAccounting.dispatched(ctx.scope, request.id, budget)
      assert {:ok, _} = Audit.receipt(ctx.scope, request.id, %{provider_cost: 0.001})
      assert {:ok, _} = Audit.finish_request(ctx.scope, request.id, :completed)
      assert :ok = LiveBudget.reconcile(ctx.scope, budget, request.id)
      assert :ok = LiveBudget.reconcile(ctx.scope, budget, request.id)
    end

    assert {:ok, resumed} = LiveBudget.open(ctx.scope, ctx.acceptance, limit: "0.20")
    assert resumed == budget

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, request(ctx, :answer).id, resumed)

    assert {:ok, status} = LiveBudget.status(ctx.scope, resumed)
    assert Decimal.equal?(status.committed_usd, "0.20")
    assert Decimal.equal?(status.reported_usd, "0.002")
    assert status.requests == 2

    assert {:error, :acceptance_mismatch} =
             LiveBudget.open(ctx.scope, ctx.acceptance, limit: "1.00")

    assert {:error, :acceptance_mismatch} =
             LiveBudget.open(ctx.scope, ctx.acceptance <> "_reset", limit: "0.20")

    assert {:error, _} = LiveBudget.open(scope_fixture(), ctx.acceptance, limit: "0.20")
  end

  test "unknown terminal cost retains money and prevents every later paid dispatch", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    first = request(ctx, :answer)
    assert :ok = RequestAccounting.dispatched(ctx.scope, first.id, budget)
    assert {:ok, _} = Audit.finish_request(ctx.scope, first.id, :ambiguous)
    assert :ok = LiveBudget.reconcile(ctx.scope, budget, first.id)
    second = request(ctx, :summary)

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, second.id, budget)

    assert {:ok, %{status: "reserved", dispatched_at: nil}} =
             Audit.get_request(ctx.scope, second.id)

    assert {:ok, status} = LiveBudget.status(ctx.scope, budget)
    assert status.unresolved == 1 and Decimal.equal?(status.committed_usd, "0.10")
    assert {:ok, _} = Audit.receipt(ctx.scope, first.id, %{provider_cost: 0})
    assert :ok = LiveBudget.reconcile(ctx.scope, budget, first.id)
    assert :ok = RequestAccounting.dispatched(ctx.scope, second.id, budget)
  end

  test "budget denial and absent accounting cannot mark a request or acquire a charge", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance, limit: "0.05")
    req = request(ctx, :answer)

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, req.id, budget)

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, nil, budget)

    assert {:error, _} = RequestAccounting.dispatched(scope_fixture(), req.id, budget)
    assert {:ok, %{status: "reserved"}} = Audit.get_request(ctx.scope, req.id)
    assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
  end

  test "one actual wire owns the persistent flight even across independent guards", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    requests = for _ <- 1..2, do: request(ctx, :answer)

    results =
      Task.async_stream(requests, fn req ->
        RequestAccounting.dispatched(ctx.scope, req.id, budget)
      end)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &(&1 == :ok)) == 1
    assert Enum.count(results, &(&1 == {:error, :accounting_unavailable})) == 1
    assert {:ok, %{requests: 1, unresolved: 1}} = LiveBudget.status(ctx.scope, budget)
  end

  test "late higher receipts update the high water, halt overshoot, and cannot admit another wire",
       ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    first = request(ctx, :answer)
    assert :ok = RequestAccounting.dispatched(ctx.scope, first.id, budget)
    {:ok, _} = Audit.receipt(ctx.scope, first.id, %{provider_cost: 0.001})
    {:ok, _} = Audit.finish_request(ctx.scope, first.id, :completed)
    assert :ok = LiveBudget.reconcile(ctx.scope, budget, first.id)
    {:ok, _} = Audit.receipt(ctx.scope, first.id, %{provider_cost: 0.20})
    assert :ok = LiveBudget.reconcile(ctx.scope, budget, first.id)
    assert {:ok, %{halted: true} = status} = LiveBudget.status(ctx.scope, budget)
    assert Decimal.equal?(status.reported_usd, "0.20")

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, request(ctx, :answer).id, budget)

    {:ok, _} = Audit.receipt(ctx.scope, first.id, %{provider_cost: 0})
    assert {:ok, status} = LiveBudget.status(ctx.scope, budget)
    assert Decimal.equal?(status.reported_usd, "0.20")
  end

  test "positive provider costs retain exact precision in the permanent receipt", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    first = request(ctx, :answer)
    assert :ok = RequestAccounting.dispatched(ctx.scope, first.id, budget)
    {:ok, _} = Audit.receipt(ctx.scope, first.id, %{provider_cost: 1.0e-13})
    {:ok, _} = Audit.finish_request(ctx.scope, first.id, :completed)
    assert {:ok, status} = LiveBudget.status(ctx.scope, budget)
    assert Decimal.equal?(status.reported_usd, "0.0000000000001")
  end

  test "late settlement allows suspension but refuses forged tenant public identity", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    forged = %{ctx.scope | tenant_public_id: "ten_forged_identity"}
    assert {:error, _} = LiveBudget.status(forged, budget)
    assert {:error, _} = LiveBudget.reconcile(forged, budget, nil)
    tenant = AgenticAssistantPlatformVe.Tenants.get_tenant(ctx.scope.tenant_id)
    {:ok, _} = AgenticAssistantPlatformVe.Tenants.update_tenant(tenant, %{status: "suspended"})
    assert :ok = LiveBudget.reconcile(ctx.scope, budget, nil)
  end

  test "failed monetary persistence rolls back the durable dispatch mark", ctx do
    {:ok, budget} = LiveBudget.open(ctx.scope, ctx.acceptance)
    req = request(ctx, :answer)

    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE assistant_live_charges ADD CONSTRAINT synthetic_charge_failure CHECK (id <> '#{req.id}') NOT VALID",
      [],
      log: false
    )

    assert {:error, :accounting_unavailable} =
             RequestAccounting.dispatched(ctx.scope, req.id, budget)

    assert {:ok, %{status: "reserved", dispatched_at: nil}} = Audit.get_request(ctx.scope, req.id)
    assert {:ok, %{requests: 0}} = LiveBudget.status(ctx.scope, budget)
  end

  defp request(ctx, purpose) do
    {:ok, run} =
      Audit.start(ctx.scope, %{
        session_public_id: "chat_sess_live_budget",
        turn_public_id: "chat_turn_live_budget_#{System.unique_integer([:positive])}",
        attempt: 1,
        config_hash: String.duplicate("a", 64)
      })

    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, purpose)
    request
  end
end
