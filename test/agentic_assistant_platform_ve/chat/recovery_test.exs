defmodule AgenticAssistantPlatformVe.Chat.RecoveryTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Assistant.{Audit, Run, RunRequest}
  alias AgenticAssistantPlatformVe.Chat.{Recovery, Turn, TurnEvent, TurnLifecycle}
  alias AgenticAssistantPlatformVe.Providers.Model

  test "recovery worker rejects invalid scope and honors valid tenant scope" do
    {scope, _, _, _, run, request} = orphan()
    {_, _, _, _, other_run, other_request} = orphan()

    for invalid <- [nil, "invalid", 0, -1] do
      assert {:cancel, "invalid_scope"} =
               Chat.Workers.RecoveryWorker.perform(%Oban.Job{args: %{"tenant_id" => invalid}})

      assert Repo.get!(Run, run.id).status == "running"
      assert Repo.get!(Run, other_run.id).status == "running"
    end

    assert :ok =
             Chat.Workers.RecoveryWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id}
             })

    assert Repo.get!(Run, run.id).status == "ambiguous"
    assert Repo.get!(RunRequest, request.id).status == "ambiguous"
    assert Repo.get!(Run, other_run.id).status == "running"
    assert Repo.get!(RunRequest, other_request.id).status == "dispatched"
  end

  test "eligible recovery work is not starved by a full batch of runnable queued turns" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    for n <- 1..201 do
      {:ok, _, :created} =
        Chat.submit_turn(scope, session.public_id, origin, "fair_recovery_#{n}", "Hola")
    end

    {:ok, later} = Chat.start_session(scope, %{origin: origin})

    {:ok, turn, :created} =
      Chat.submit_turn(scope, later.public_id, origin, "fair_recovery_later", "Hola")

    {:ok, _, _} = TurnLifecycle.claim(scope, turn.id)

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
    assert Repo.get!(Turn, turn.id).status == "failed"
  end

  test "old attempts classify separately and terminal runs still settle pending requests" do
    {scope, session, origin, original, first, sent} = orphan()

    {:ok, queued, :retried} =
      Chat.retry_turn(scope, session.public_id, origin, original.public_id, "second_orphan_key")

    {:ok, _, snapshot} = TurnLifecycle.claim(scope, queued.id)
    {:ok, second} = Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("d", 64)))

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "synthetic-fixture"
    }

    {:ok, unsent} = Audit.reserve_request(scope, second.id, model, :answer)
    {:ok, _} = TurnLifecycle.cancel(scope, session.public_id, origin, original.public_id)

    {:ok, _, :retried} =
      Chat.retry_turn(scope, session.public_id, origin, original.public_id, "third_orphan_key")

    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
    assert Repo.get!(Run, first.id).status == "ambiguous"
    assert Repo.get!(RunRequest, sent.id).status == "ambiguous"
    assert Repo.get!(Run, second.id).status == "failed"
    assert Repo.get!(RunRequest, unsent.id).status == "failed"

    Repo.update_all(from(r in RunRequest, where: r.id == ^unsent.id),
      set: [status: "reserved", completed_at: nil]
    )

    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
    assert Repo.get!(Run, second.id).status == "failed"
    assert Repo.get!(RunRequest, unsent.id).status == "failed"
  end

  test "malformed explicit recovery scope cannot broaden to other tenants" do
    {scope, _, _, turn, _, _} = orphan()
    assert {:error, :invalid_scope} = Recovery.run(tenant_id: nil)
    assert Repo.get!(Turn, turn.id).status == "cancelled"
    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
  end

  for retry <- [:terminal, :queued, :running] do
    @retry retry
    test "recovery settles cancelled orphan accounting with #{@retry} current state" do
      {scope, session, origin, original, run, request} = orphan()

      terminal =
        Repo.one!(from(e in TurnEvent, where: e.chat_turn_id == ^original.id and e.terminal))

      current =
        if @retry != :terminal do
          {:ok, queued, :retried} =
            Chat.retry_turn(
              scope,
              session.public_id,
              origin,
              original.public_id,
              "orphan_retry_key"
            )

          if @retry == :running do
            {:ok, running, snapshot} = TurnLifecycle.claim(scope, queued.id)

            {:ok, active} =
              Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("c", 64)))

            {running, active}
          else
            {queued, nil}
          end
        else
          {Repo.get!(Turn, original.id), nil}
        end

      {before_turn, active} = current
      jobs = Repo.aggregate(Oban.Job, :count)
      assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
      assert {:ok, 0} = Recovery.run(tenant_id: scope.tenant_id)
      assert Repo.get!(Turn, original.id) == before_turn
      assert Repo.get!(TurnEvent, terminal.id) == terminal
      assert Repo.get!(Run, run.id).status == "ambiguous"
      assert Repo.get!(RunRequest, request.id).status == "ambiguous"
      assert Repo.get!(RunRequest, request.id).provider_cost == nil
      if active, do: assert(Repo.get!(Run, active.id).status == "running")
      assert Repo.aggregate(Oban.Job, :count) == jobs
    end
  end

  defp orphan do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "orphan_initial", "Hola")

    {:ok, _, snapshot} = TurnLifecycle.claim(scope, turn.id)
    {:ok, run} = Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("c", 64)))

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "synthetic-fixture"
    }

    {:ok, request} = Audit.reserve_request(scope, run.id, model, :answer)
    {:ok, _} = Audit.mark_dispatched(scope, request.id)
    # Simulate process death between the durable cancellation and guard cleanup.
    {:ok, _} = TurnLifecycle.cancel(scope, session.public_id, origin, turn.public_id)
    {scope, session, origin, turn, run, request}
  end

  for dispatched <- [false, true] do
    @dispatched dispatched
    test "restart settles #{(@dispatched && "dispatched") || "never dispatched"} work without enqueueing inference" do
      scope = scope_fixture()
      origin = origin_fixture(scope).origin
      {:ok, session} = Chat.start_session(scope, %{origin: origin})

      {:ok, turn, :created} =
        Chat.submit_turn(scope, session.public_id, origin, "recovery_initial", "Hola")

      {:ok, running, snapshot} = TurnLifecycle.claim(scope, turn.id)
      {:ok, run} = Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("a", 64)))

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: Ecto.UUID.generate(),
        provider: :openai,
        model: "synthetic-fixture"
      }

      {:ok, request} = Audit.reserve_request(scope, run.id, model, :answer)
      if @dispatched, do: Audit.mark_dispatched(scope, request.id)
      due = DateTime.add(DateTime.utc_now(:second), -1)
      Repo.update_all(from(t in Turn, where: t.id == ^turn.id), set: [deadline_at: due])
      jobs = Repo.aggregate(Oban.Job, :count)

      {:ok, _} =
        Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{status: "suspended"})

      assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
      assert {:ok, 0} = Recovery.run(tenant_id: scope.tenant_id)

      assert Repo.get!(Turn, turn.id).error_type ==
               if(@dispatched, do: "ambiguous_send", else: "worker_lost")

      assert Repo.get!(Run, run.id).status == if(@dispatched, do: "ambiguous", else: "failed")

      assert Repo.get!(RunRequest, request.id).status ==
               if(@dispatched, do: "ambiguous", else: "failed")

      assert Repo.get!(RunRequest, request.id).provider_cost == nil
      assert Repo.aggregate(Oban.Job, :count) == jobs
      assert {:error, :stale_attempt} = TurnLifecycle.fail(scope, running, :worker_lost)
    end
  end

  test "a completed dispatched summary still makes a lost reserved answer ambiguous" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "recovery_summary", "Hola")

    {:ok, _, snapshot} = TurnLifecycle.claim(scope, turn.id)
    {:ok, run} = Audit.start(scope, Map.put(snapshot, :config_hash, String.duplicate("b", 64)))

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "synthetic-fixture"
    }

    {:ok, summary} = Audit.reserve_request(scope, run.id, model, :summary)
    {:ok, _} = Audit.mark_dispatched(scope, summary.id)
    {:ok, _} = Audit.finish_request(scope, summary.id, :completed)
    {:ok, answer} = Audit.reserve_request(scope, run.id, model, :answer)

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
    assert Repo.get!(Turn, turn.id).error_type == "ambiguous_send"
    assert Repo.get!(RunRequest, summary.id).status == "completed"
    assert Repo.get!(RunRequest, answer.id).status == "failed"
  end

  test "lost queued work is terminal while available jobs remain eligible" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    {:ok, first, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "recovery_queued_first", "Hola")

    {:ok, second, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "recovery_queued_second", "Hola")

    Repo.update_all(
      from(j in Oban.Job,
        where: fragment("?->>'chat_turn_id' = ?", j.args, ^to_string(first.id))
      ),
      set: [state: "discarded"]
    )

    assert {:ok, 1} = Recovery.run(tenant_id: scope.tenant_id)
    assert Repo.get!(Turn, first.id).status == "failed"
    assert Repo.get!(Turn, second.id).status == "queued"
    assert {:ok, _} = Chat.cancel_turn(scope, session.public_id, origin, second.public_id)
  end

  test "deadline watchdog settles an owned suspended turn and cannot affect a retry" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    {:ok, session} = Chat.start_session(scope, %{origin: origin})

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "recovery_watchdog", "Hola")

    {:ok, running, _} = TurnLifecycle.claim(scope, turn.id)

    Repo.update_all(from(t in Turn, where: t.id == ^turn.id),
      set: [deadline_at: DateTime.add(DateTime.utc_now(:second), -1)]
    )

    {:ok, _} = Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{status: "suspended"})

    assert :ok =
             Chat.Workers.TurnDeadlineWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => scope.tenant_id,
                 "chat_turn_id" => turn.id,
                 "attempt_generation" => running.attempt_generation
               }
             })

    assert Repo.get!(Turn, turn.id).status == "failed"
  end
end
