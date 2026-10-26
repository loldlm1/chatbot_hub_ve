defmodule AgenticAssistantPlatformVe.Assistant.RunAuditTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.Audit
  alias AgenticAssistantPlatformVe.Providers.Model

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "fixture-model"
    }

    attrs = %{
      session_public_id: "chat_sess_synthetic",
      turn_public_id: "chat_turn_synthetic",
      attempt: 1,
      config_hash: String.duplicate("a", 64)
    }

    %{scope: scope, model: model, attrs: attrs}
  end

  test "unknown usage remains null, explicit zero persists and repeated cumulative receipts replace rather than add",
       ctx do
    assert {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    assert {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    assert {:ok, request} = Audit.mark_dispatched(ctx.scope, request.id)
    assert {:ok, unknown} = Audit.get_request(ctx.scope, request.id)
    assert unknown.input_tokens == nil
    assert unknown.provider_cost == nil

    assert {:ok, _} =
             Audit.receipt(ctx.scope, request.id, %{
               input_tokens: 12,
               output_tokens: 0,
               private_payload: "synthetic-private"
             })

    assert {:ok, _} = Audit.receipt(ctx.scope, request.id, %{input_tokens: 12, output_tokens: 0})

    assert {:ok, _} =
             Audit.receipt(ctx.scope, request.id, %{input_tokens: nil, provider_cost: 0.15})

    assert {:ok, result} = Audit.get_request(ctx.scope, request.id)
    assert result.input_tokens == 12
    assert result.output_tokens == 0
    assert result.total_tokens == nil
    assert result.provider_cost == nil
    refute Map.has_key?(Map.from_struct(result), :private_payload)
    assert {:error, :not_found} = Audit.get_request(scope_fixture(), request.id)
  end

  test "dispatch is one way, receipt after terminal cancellation retains facts and cannot change outcome",
       ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :summary)
    assert {:error, :not_dispatched} = Audit.receipt(ctx.scope, request.id, %{input_tokens: 2})
    assert {:ok, _} = Audit.mark_dispatched(ctx.scope, request.id)
    assert {:error, :request_already_sent} = Audit.mark_dispatched(ctx.scope, request.id)
    assert {:ok, _} = Audit.finish_request(ctx.scope, request.id, :cancelled)
    assert {:ok, _} = Audit.receipt(ctx.scope, request.id, %{input_tokens: 7})
    assert {:ok, request} = Audit.get_request(ctx.scope, request.id)
    assert request.status == "cancelled"
    assert request.input_tokens == 7
    assert {:error, :already_terminal} = Audit.finish_request(ctx.scope, request.id, :completed)

    assert {:ok, _} =
             Audit.finish_run(ctx.scope, run.id, :cancelled, %{tool_rounds: 2, tool_calls: 3})

    assert {:error, :run_not_active} =
             Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
  end

  test "scope, model, fixed metadata, eight requests and cost provider are enforced", ctx do
    assert {:error, :invalid_metadata} =
             Audit.start(ctx.scope, %{ctx.attrs | config_hash: "synthetic-private"})

    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    foreign = scope_fixture()
    assert {:error, :not_found} = Audit.reserve_request(foreign, run.id, ctx.model, :answer)

    assert {:error, :forbidden} =
             Audit.reserve_request(
               ctx.scope,
               run.id,
               %{ctx.model | tenant_id: foreign.tenant_id},
               :answer
             )

    for n <- 1..8 do
      assert {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
      assert request.ordinal == n
    end

    assert {:error, :request_limit} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    {:ok, other} = Audit.start(ctx.scope, %{ctx.attrs | attempt: 2})
    router = %{ctx.model | provider: :openrouter}
    {:ok, request} = Audit.reserve_request(ctx.scope, other.id, router, :answer)
    {:ok, _} = Audit.mark_dispatched(ctx.scope, request.id)

    {:ok, _} =
      Audit.receipt(ctx.scope, request.id, %{provider_cost: 0, input_tokens: -1, total_tokens: 0})

    {:ok, request} = Audit.get_request(ctx.scope, request.id)
    assert Decimal.equal?(request.provider_cost, 0)
    assert request.cost_currency == nil
    assert request.input_tokens == nil
    assert request.total_tokens == 0
  end

  test "unsent reservations never acquire usage or successful completion", ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    {:ok, first} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    assert {:error, :not_dispatched} = Audit.finish_request(ctx.scope, first.id, :completed)
    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    assert {:ok, _} = Audit.finish_request(ctx.scope, request.id, :cancelled)
    assert {:error, :not_dispatched} = Audit.receipt(ctx.scope, request.id, %{input_tokens: 9})
  end

  test "deadline, authentication and admission failures persist fixed reasons", ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)

    for reason <- [:deadline_exceeded, :provider_authentication_failed, :capacity_limited] do
      {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
      {:ok, _} = Audit.mark_dispatched(ctx.scope, request.id)
      assert {:ok, terminal} = Audit.finish_request(ctx.scope, request.id, :failed, reason)
      assert terminal.status == "failed"
      assert terminal.reason == Atom.to_string(reason)
    end
  end

  test "a forged identity cannot mutate another tenant's request", ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    forged = %{scope_fixture() | tenant_id: ctx.scope.tenant_id}
    assert {:error, :forbidden} = Audit.mark_dispatched(forged, request.id)
    assert {:error, :forbidden} = Audit.receipt(forged, request.id, %{input_tokens: 100})
  end

  test "a cancelled run cannot dispatch a previously reserved request", ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    assert {:ok, _} = Audit.finish_run(ctx.scope, run.id, :cancelled, %{})
    assert {:error, :run_not_active} = Audit.mark_dispatched(ctx.scope, request.id)
  end

  test "reported positive provider costs retain sub-picodollar precision instead of becoming zero",
       ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    router = %{ctx.model | provider: :openrouter}

    for cost <- [0.0000000000001, 0.123456789012345] do
      {:ok, request} = Audit.reserve_request(ctx.scope, run.id, router, :answer)
      {:ok, _} = Audit.mark_dispatched(ctx.scope, request.id)
      assert {:ok, _} = Audit.receipt(ctx.scope, request.id, %{provider_cost: cost})
      {:ok, saved} = Audit.get_request(ctx.scope, request.id)
      assert Decimal.equal?(saved.provider_cost, Decimal.from_float(cost))
    end
  end

  test "request callbacks cannot accept a completion conflicting with durable cancellation",
       ctx do
    {:ok, run} = Audit.start(ctx.scope, ctx.attrs)
    {:ok, request} = Audit.reserve_request(ctx.scope, run.id, ctx.model, :answer)
    {:ok, _} = Audit.mark_dispatched(ctx.scope, request.id)
    {:ok, _} = Audit.finish_request(ctx.scope, request.id, :cancelled)

    callbacks =
      AgenticAssistantPlatformVe.Assistant.RequestAccounting.callbacks(
        ctx.scope,
        request.id,
        fn -> :ok end
      )

    assert {:error, :accounting_unavailable} = callbacks[:on_request_outcome].(:completed, nil)
  end
end
