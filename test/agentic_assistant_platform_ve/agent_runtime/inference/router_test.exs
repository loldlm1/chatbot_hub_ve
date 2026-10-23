defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.RouterTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Connections,
    ProviderConnection,
    Router,
    Settlement
  }

  defmodule OriginalCredentialAccounting do
    def fetch(%{"api_key" => "PRIVATE-ORIGINAL"}, id), do: {:ok, %{id: id, cost: "0.05"}}
    def fetch(_, _), do: {:error, :wrong_originating_credentials}
  end

  defmodule RacingAccounting do
    def fetch(_, id) do
      {:ok, _} = Settlement.observe(Process.get(:accounting_permit), id, "0")
      {:ok, %{id: id, cost: "0.05"}}
    end
  end

  defmodule FinalAccounting do
    def fetch(_, id), do: {:ok, %{id: id, cost: "0.05"}}
  end

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])

    old_prices =
      Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "1000",
        completion_usd_per_million: "1000",
        request_usd: "0",
        max_input_tokens: 16_384,
        max_tokens: 100,
        charged_output_bound: 100,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old)

      Application.put_env(
        :agentic_assistant_platform_ve,
        :qualified_openrouter_pricing,
        old_prices
      )
    end)

    scope = scope_fixture()

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    owner = {:tenant, scope.tenant_id}
    session = chat_session_fixture(scope)

    {:ok, run} =
      AgentRuntime.enqueue(owner, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(owner, run.id)
    %{ref: ref, scope: owner, run: run, lease: lease}
  end

  test "native diagnostics count actual sends and preserve absent usage and zero", f do
    {:ok, connection} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    ready!(connection, "exact-model")
    {:ok, first} = Router.prepare(f.lease, request())
    {:ok, _} = Router.start(first, f.lease, "synthetic first send")

    assert {:ok, _} =
             Settlement.observe_usage(first, %{"input_tokens" => 0, "output_tokens" => 12})

    {:ok, _} = Settlement.close(first, :completed)
    {:ok, second} = Router.prepare(f.lease, request())
    {:ok, _} = Router.start(second, f.lease, "synthetic second send")
    {:ok, _} = Settlement.close(second, :completed)
    {:ok, unsent} = Router.prepare(f.lease, request())
    {:ok, _} = Settlement.release_unsent(unsent)
    rows = AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches.list(f.scope)
    assert length(rows) == 2
    one = Enum.find(rows, &(&1.id == first.id))
    assert one.input_tokens == 0 and one.output_tokens == 12
    assert is_nil(one.provider_actual_cost_micros)
    assert one.usage_source == "provider_reported"
    two = Enum.find(rows, &(&1.id == second.id))
    assert is_nil(two.input_tokens) and is_nil(two.output_tokens)
    assert two.usage_source == "missing"

    assert {:error, :not_found} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches.get(
               {:tenant, scope_fixture().tenant_id},
               first.id
             )

    project_usage(first.id)
    project_usage(second.id)
    events = Repo.all(AgenticAssistantPlatformVe.Usage.Event)
    assert length(events) == 2

    assert Enum.all?(
             events,
             &(&1.llm_attempt_count == 1 and &1.reference_type == "agent_dispatch")
           )

    assert Enum.sort(Enum.map(events, & &1.reference_public_id)) ==
             Enum.sort([first.id, second.id])

    refute inspect(rows) =~ "synthetic first send"
    refute inspect(rows) =~ "PRIVATE"
  end

  test "raw-content expiry preserves unknown OpenRouter financial liabilities", f do
    permit = fallback!(f)
    {:ok, _} = Settlement.close(permit, :completed)
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Reservation
    before = Repo.get!(Reservation, permit.id)
    now = DateTime.utc_now()

    Repo.update_all(from(r in Run, where: r.id == ^f.run.id),
      set: [content_expires_at: DateTime.add(now, -1)]
    )

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.Retention.prune(
               now: now,
               tenant_id: elem(f.scope, 1)
             )

    assert Repo.get!(Run, f.run.id)
    after_expiry = Repo.get!(Reservation, permit.id)
    assert after_expiry.reserved_micros == before.reserved_micros
    assert after_expiry.actual_micros == nil
    assert after_expiry.status == before.status

    assert {:ok, %{accounting_status: "unknown"}} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches.get(f.scope, permit.id)
  end

  test "completed inference keeps unknown fallback cost distinct from settled zero", f do
    permit = fallback!(f)
    {:ok, _} = Settlement.close(permit, :completed)

    assert {:ok, row} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches.get(f.scope, permit.id)

    assert row.outcome == "completed" and row.accounting_status == "unknown"
    assert is_nil(row.provider_actual_cost_micros)
    assert {:ok, _} = Settlement.observe(permit, "native-audit-generation", "0")

    assert {:ok, row} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches.get(f.scope, permit.id)

    assert row.outcome == "completed" and row.accounting_status == "finished"
    assert row.provider_actual_cost_micros == 0

    scope =
      AgenticAssistantPlatformVe.Tenants.get_tenant!(elem(f.scope, 1))
      |> AgenticAssistantPlatformVe.Tenants.scope_for_tenant()

    {:ok, filters} = AgenticAssistantPlatformVe.AdminOperations.Filters.parse(%{})

    assert [conversation] =
             AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer.list(scope, filters).rows

    assert conversation.known_cost_micros == 0

    assert AgenticAssistantPlatformVe.AdminOperations.NativeDiagnostics.summary(scope).provider_actual_cost_micros ==
             0

    project_usage(permit.id)
    assert [event] = Repo.all(AgenticAssistantPlatformVe.Usage.Event)
    assert event.metadata["cost_known"] == true
    assert event.provider_actual_cost_micros == 0
  end

  test "financial settlement commits even if its durable usage projection fails", f do
    permit = fallback!(f)
    dispatch = Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, permit.id)
    # A deliberately invalid diagnostics dimension simulates a projection failure.
    dispatch |> Ecto.Changeset.change(model: String.duplicate("x", 200)) |> Repo.update!()
    assert {:ok, _} = Settlement.observe(permit, "oversized-authoritative-charge", "3000")

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.Reservation, permit.id).actual_micros ==
             3_000_000_000

    assert {:error, :allowance_reconciliation_required} = Router.prepare(f.lease, request())

    assert_enqueued(
      worker: AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker,
      args: %{"dispatch_id" => permit.id}
    )

    assert {:error, :usage_projection_unavailable} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker.perform(
               %Oban.Job{args: %{"dispatch_id" => permit.id}}
             )

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.Reservation, permit.id).actual_micros ==
             3_000_000_000

    Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, permit.id)
    |> Ecto.Changeset.change(model: "synthetic/model")
    |> Repo.update!()

    project_usage(permit.id)
    assert [event] = Repo.all(AgenticAssistantPlatformVe.Usage.Event)
    assert event.provider_actual_cost_micros == 3_000_000_000
  end

  test "abandoned actual sends remain represented after recovery without provider metadata", f do
    permit = fallback!(f)

    Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, permit.id)
    |> Ecto.Changeset.change(permit_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    assert {:ok, 1} = Admission.transaction(fn now -> Settlement.reap!(now) end)
    project_usage(permit.id)
    assert [event] = Repo.all(AgenticAssistantPlatformVe.Usage.Event)
    assert event.llm_attempt_count == 1
    assert event.metadata["cost_known"] == false
    assert event.metadata["usage_source"] == "missing"
  end

  test "rerolling a mutable dispatch replaces obsolete status groups", f do
    {:ok, connection} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    ready!(connection, "exact-model")
    {:ok, permit} = Router.prepare(f.lease, request())
    {:ok, _} = Router.start(permit, f.lease, "synthetic rollup send")
    {:ok, _} = Settlement.observe_usage(permit, %{"input_tokens" => 0})
    date = Date.utc_today()
    {:tenant, tenant_id} = f.scope
    project_usage(permit.id)
    assert {:ok, _} = AgenticAssistantPlatformVe.Usage.rollup_tenant_date(tenant_id, date)
    {:ok, _} = Settlement.close(permit, :completed)
    project_usage(permit.id)
    assert {:ok, _} = AgenticAssistantPlatformVe.Usage.rollup_tenant_date(tenant_id, date)

    assert Repo.aggregate(AgenticAssistantPlatformVe.Usage.DailyRollup, :sum, :llm_attempt_count) ==
             1
  end

  defp project_usage(id) do
    assert :ok =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker.perform(
               %Oban.Job{args: %{"dispatch_id" => id}}
             )
  end

  test "store input ceiling is independent of reserved output while verified context covers both",
       f do
    {:ok, connection} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    ready!(connection, "exact-model", 32_768)
    assert {:ok, permit} = Router.prepare(f.lease, %{input_tokens: 16_000, max_tokens: 2_000})
    assert {:ok, _} = Settlement.release_unsent(permit)

    assert {:error, :context_limit} =
             Router.prepare(f.lease, %{input_tokens: 16_001, max_tokens: 1})

    ready!(connection, "exact-model", 17_000)

    assert {:error, :context_limit} =
             Router.prepare(f.lease, %{input_tokens: 16_000, max_tokens: 2_000})
  end

  test "admission requires exact proof and a one-use, current dispatch capability", f do
    {:ok, pending} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    assert {:error, :provider_unverified} = Router.prepare(f.lease, request())
    ready!(pending, "exact-model")
    assert {:ok, permit} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(permit, f.lease, "canonical-request")
    assert {:error, :dispatch_consumed} = Router.start(permit, f.lease, "canonical-request")
    assert Repo.get!(Run, f.run.id).provider_calls == 1
    refute inspect(permit) =~ "PRIVATE"
    assert {:ok, _} = Settlement.close(permit, :completed)
    assert {:ok, next} = Router.prepare(f.lease, request())
    Connections.disconnect(f.ref, f.scope, pending.id)
    assert {:error, :provider_unverified} = Router.start(next, f.lease, "canonical-request")
  end

  test "eligible primary failure selects sticky fallback and holds each ambiguous retry separately",
       f do
    {:ok, primary} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-FALLBACK")
    ready!(primary, "exact-model")
    ready!(fallback, "synthetic/model")
    assert {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    assert {:ok, first} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(first, f.lease, "primary")
    assert {:ok, _} = Settlement.close(first, :quota)
    retry = Map.put(request(), :invocation_id, first.invocation_id)
    assert {:ok, second} = Router.prepare(f.lease, retry)
    assert second.provider == :openrouter
    assert {:ok, _} = Router.start(second, f.lease, "fallback")
    assert {:ok, _} = Settlement.close(second, :timeout)
    assert {:error, :retry_exhausted} = Router.prepare(f.lease, retry)
    assert {:ok, third} = Router.prepare(f.lease, request())
    assert third.provider == :openrouter
    assert {:ok, %{held_micros: held}} = Allowances.status(f.ref, f.scope)
    assert held == 2 * 200_000
    assert {:ok, _} = Allowances.configure(f.ref, f.scope, false)
    assert {:error, :fallback_disabled} = Router.start(third, f.lease, "late")
    assert {:ok, _} = Settlement.release_unsent(third)
    assert {:ok, %{held_micros: 200_000}} = Allowances.status(f.ref, f.scope)
    assert {:ok, _} = Settlement.observe(second, "generation-owned", "0")
    assert {:ok, _} = Settlement.observe(second, "generation-owned", "0")
    assert {:ok, %{held_micros: 0, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  test "authentication failure cannot trigger paid fallback", f do
    {:ok, primary} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE")
    ready!(primary, "exact-model")
    assert {:ok, first} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(first, f.lease, "primary")
    assert {:ok, _} = Settlement.close(first, :authentication)

    assert {:error, :provider_stopped} =
             Router.prepare(f.lease, Map.put(request(), :invocation_id, first.invocation_id))

    assert Repo.get!(Run, f.run.id).selected_provider == nil
  end

  test "conflicting charges quarantine conservative liability until authoritative reconciliation",
       f do
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-FALLBACK")
    ready!(fallback, "synthetic/model")

    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(selected_provider: "openrouter")
    |> Repo.update!()

    assert {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    assert {:ok, permit} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(permit, f.lease, "fallback")
    assert {:ok, prepared} = Router.prepare(f.lease, request())
    assert {:ok, _} = Settlement.observe(permit, "owned-generation", "0")
    assert {:ok, _} = Settlement.close(permit, :completed)
    assert {:ok, _} = Settlement.observe(permit, "owned-generation", "1")
    assert {:ok, %{held_micros: 1_200_000, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
    assert {:error, :allowance_reconciliation_required} = Router.prepare(f.lease, request())

    assert {:error, :allowance_reconciliation_required} =
             Router.start(prepared, f.lease, "late-fallback")
  end

  test "releasing definitely unsent preparations does not consume actual retry attempts", f do
    {:ok, primary} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE")
    ready!(primary, "exact-model")
    assert {:ok, first} = Router.prepare(f.lease, request())
    assert {:ok, _} = Settlement.release_unsent(first)

    assert {:ok, second} =
             Router.prepare(f.lease, Map.put(request(), :invocation_id, first.invocation_id))

    assert {:ok, _} = Settlement.release_unsent(second)

    assert {:ok, third} =
             Router.prepare(f.lease, Map.put(request(), :invocation_id, first.invocation_id))

    assert {:ok, _} = Router.start(third, f.lease, "actual-primary")
    assert Repo.get!(Run, f.run.id).provider_calls == 1
    assert Repo.get!(AgentRuntime.Inference.Dispatch, third.id).attempt == 1
  end

  test "a charge above the qualified bound settles truthfully and disables further fallback", f do
    permit = fallback!(f)
    assert {:ok, prepared} = Router.prepare(f.lease, request())
    assert {:ok, _} = Settlement.observe(permit, "owned-overcharge", "0.3")
    assert {:ok, _} = Settlement.close(permit, :completed)

    assert {:ok, %{spent_micros: 300_000, held_micros: 200_000}} =
             Allowances.status(f.ref, f.scope)

    assert {:error, :allowance_reconciliation_required} = Router.start(prepared, f.lease, "late")
    Allowances.configure(f.ref, f.scope, false)
    Allowances.configure(f.ref, f.scope, true)
    assert {:error, :allowance_reconciliation_required} = Router.prepare(f.lease, request())
    assert Repo.get!(AgentRuntime.Inference.Dispatch, permit.id).outcome == "ineligible"
  end

  test "lease reaping preserves an observed financial stop outcome", f do
    permit = fallback!(f)
    assert {:ok, _} = Settlement.observe(permit, "owned-expired-overcharge", "0.3")

    assert {:ok, 1} =
             Admission.transaction(fn now -> Settlement.reap!(DateTime.add(now, 60, :second)) end)

    assert Repo.get!(AgentRuntime.Inference.Dispatch, permit.id).outcome == "ineligible"
    assert {:ok, %{spent_micros: 300_000, held_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  test "conflicting generation identity retains liability and cannot be cleared by a single lookup",
       f do
    permit = fallback!(f)
    assert {:ok, _} = Settlement.observe(permit, "owned-first", "0")
    assert {:ok, _} = Settlement.close(permit, :completed)
    assert {:ok, dispatch} = Settlement.observe(permit, "owned-second", "0.1")
    assert dispatch.status == "unknown"
    assert {:ok, %{held_micros: 200_000, spent_micros: 0}} = Allowances.status(f.ref, f.scope)

    assert {:error, :accounting_pending} =
             AgentRuntime.Inference.ReconciliationWorker.reconcile(permit.id, FinalAccounting)

    assert {:error, :allowance_reconciliation_required} = Router.prepare(f.lease, request())

    assert_raise RuntimeError, ~r/accounting unavailable/, fn ->
      AgentRuntime.Inference.ReqLLMClient.capture_accounting(
        permit,
        %ReqLLM.StreamChunk{type: :meta, metadata: %{response_id: "owned-second"}}
      )
    end
  end

  test "unsafe generation identity cannot discard contradictory charge evidence", f do
    permit = fallback!(f)
    Settlement.observe(permit, "owned-safe-generation", "0")
    Settlement.close(permit, :completed)
    assert {:ok, dispatch} = Settlement.observe(permit, "PRIVATE unsafe generation", "1")
    assert dispatch.status == "unknown"
    assert dispatch.generation_id == "owned-safe-generation"
    assert {:ok, %{held_micros: 1_000_000, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
    assert {:error, :allowance_reconciliation_required} = Router.prepare(f.lease, request())
  end

  test "SDK floating-point usage cannot release a hold before lossless accounting", f do
    permit = fallback!(f)
    assert {:ok, _} = Settlement.observe(permit, "owned-decimal-evidence", 0.1)
    assert {:ok, _} = Settlement.close(permit, :completed)
    assert {:ok, %{held_micros: 200_000, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
    assert :ok = AgentRuntime.Inference.ReconciliationWorker.reconcile(permit.id, FinalAccounting)
    assert {:ok, %{held_micros: 0, spent_micros: 50_000}} = Allowances.status(f.ref, f.scope)
  end

  test "a streaming settlement racing reconciliation stays retryable with its held conflict", f do
    permit = fallback!(f)
    Settlement.observe(permit, "owned-race", nil)
    Settlement.close(permit, :timeout)
    Process.put(:accounting_permit, permit)

    assert {:error, :accounting_pending} =
             AgentRuntime.Inference.ReconciliationWorker.reconcile(permit.id, RacingAccounting)

    assert Repo.get!(AgentRuntime.Inference.Dispatch, permit.id).status == "unknown"
    assert {:ok, %{held_micros: 200_000}} = Allowances.status(f.ref, f.scope)
    assert :ok = AgentRuntime.Inference.ReconciliationWorker.reconcile(permit.id, FinalAccounting)
    assert {:ok, %{held_micros: 0, spent_micros: 50_000}} = Allowances.status(f.ref, f.scope)
  end

  test "a completed lookup does not prevent scheduling a later charge conflict", f do
    permit = fallback!(f)
    Settlement.observe(permit, "owned-later-conflict", nil)
    Settlement.close(permit, :timeout)

    jobs =
      from(j in Oban.Job,
        where:
          j.worker == "AgenticAssistantPlatformVe.AgentRuntime.Inference.ReconciliationWorker" and
            fragment("?->>'dispatch_id' = ?", j.args, ^permit.id)
      )

    assert Repo.aggregate(jobs, :count) == 1
    Repo.update_all(jobs, set: [state: "completed"])
    Settlement.observe(permit, "owned-later-conflict", "0")
    Settlement.observe(permit, "owned-later-conflict", "0.05")
    assert Repo.aggregate(jobs, :count) == 2
    assert Repo.exists?(from(j in jobs, where: j.state == "available"))
  end

  test "unused primary permits cannot start after another invocation selects fallback", f do
    {:ok, primary} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-PRIMARY")
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-FALLBACK")
    ready!(primary, "exact-model")
    ready!(fallback, "synthetic/model")
    assert {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    assert {:ok, first} = Router.prepare(f.lease, request())
    assert {:ok, unused} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(first, f.lease, "primary")
    assert {:ok, _} = Settlement.close(first, :quota)

    assert {:ok, _} =
             Router.prepare(f.lease, Map.put(request(), :invocation_id, first.invocation_id))

    assert {:error, :provider_route_changed} = Router.start(unused, f.lease, "late-primary")
    assert Repo.get!(AgentRuntime.Inference.Dispatch, unused.id).status == "released"
  end

  test "UTC renewal, toggles and rotation preserve unresolved original-period liabilities", f do
    alias AgentRuntime.Inference.{Allowances.Bucket, Reservation}
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-ORIGINAL")
    ready!(fallback, "synthetic/model")

    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(selected_provider: "openrouter")
    |> Repo.update!()

    assert {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    assert {:ok, permit} = Router.prepare(f.lease, request())
    assert {:ok, _} = Router.start(permit, f.lease, "fallback")
    assert {:ok, _} = Settlement.close(permit, :timeout)
    assert {:ok, _} = Settlement.observe(permit, nil, nil)
    reservation = Repo.get!(Reservation, permit.id)
    bucket = Repo.get!(Bucket, reservation.bucket_id)
    Repo.update!(Ecto.Changeset.change(bucket, period: ~D[2020-01-01]))

    assert {:ok, %{held_micros: 0, available_micros: 9_800_000}} =
             Allowances.status(f.ref, f.scope)

    Allowances.configure(f.ref, f.scope, false)
    Allowances.configure(f.ref, f.scope, true)
    Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-ROTATED")
    assert Repo.get!(Reservation, permit.id).encrypted_credentials =~ "PRIVATE-ORIGINAL"
    assert {:ok, %{available_micros: 9_800_000}} = Allowances.status(f.ref, f.scope)
    assert {:ok, _} = Settlement.observe(permit, "owned-old-generation", nil)

    assert :ok =
             AgentRuntime.Inference.ReconciliationWorker.reconcile(
               permit.id,
               OriginalCredentialAccounting
             )

    assert {:ok, %{available_micros: 10_000_000, spent_micros: 0}} =
             Allowances.status(f.ref, f.scope)

    assert Repo.get!(Bucket, bucket.id).spent_micros == 50_000
  end

  test "the final ReqLLM wire hook requires admission and captures only private actual charges",
       f do
    alias AgentRuntime.Inference.{ChatModel, ReqLLMClient}
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-WIRE")
    ready!(fallback, "synthetic/model")

    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(selected_provider: "openrouter")
    |> Repo.update!()

    Allowances.configure(f.ref, f.scope, true)
    {:ok, permit} = Router.prepare(f.lease, %{input_tokens: 8_192, max_tokens: 100})

    {:ok, model} =
      ChatModel.new(
        provider: permit.provider,
        model: permit.model,
        auth: permit.auth,
        reasoning: permit.reasoning
      )

    body =
      Jason.encode!(%{
        model: permit.model,
        stream: true,
        messages: [%{role: "user", content: "Synthetic"}],
        max_tokens: 100,
        reasoning_effort: "low",
        provider: permit.quote.wire_policy
      })

    request =
      Finch.build(
        :post,
        "https://openrouter.ai/api/v1/chat/completions",
        [{"authorization", "Bearer PRIVATE-WIRE"}],
        body
      )

    assert_raise ArgumentError, ~r/provider dispatch rejected/, fn ->
      ReqLLMClient.admit_request(model, request, [])
    end

    opts = [dispatch_permit: permit, lease: f.lease, max_tokens: 100]
    assert ReqLLMClient.admit_request(model, request, opts).body == body

    assert_raise ArgumentError, ~r/provider dispatch rejected/, fn ->
      ReqLLMClient.admit_request(model, request, opts)
    end

    chunk = %ReqLLM.StreamChunk{
      type: :meta,
      metadata: %{response_id: "owned-wire-generation", usage: %{"cost" => "0", input_tokens: 1}}
    }

    assert ReqLLMClient.capture_accounting(permit, chunk) == chunk
    assert {:ok, %{held_micros: 0, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  defp request, do: %{input_tokens: 100, max_tokens: 100}

  defp fallback!(f) do
    {:ok, fallback} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-FALLBACK")
    ready!(fallback, "synthetic/model")

    Repo.get!(Run, f.run.id)
    |> Ecto.Changeset.change(selected_provider: "openrouter")
    |> Repo.update!()

    {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    {:ok, permit} = Router.prepare(f.lease, request())
    {:ok, _} = Router.start(permit, f.lease, "fallback")
    permit
  end

  # Synthetic proof is a transport fixture, never live account evidence.
  defp ready!(public, model, context_window \\ 16_384) do
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => model, "reasoning" => "low", "context_window" => context_window}

    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary({model, "low", context_window}))
      |> Base.encode16(case: :lower)

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => digest
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"storefront" => selection},
      proofs: %{"storefront" => proof}
    )
    |> Repo.update!()
  end
end
