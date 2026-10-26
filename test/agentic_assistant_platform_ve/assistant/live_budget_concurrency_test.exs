defmodule AgenticAssistantPlatformVe.Assistant.LiveBudgetConcurrencyTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Assistant.{Audit, LiveBudget, RequestAccounting}
  alias AgenticAssistantPlatformVe.Assistant.LiveBudget.{Budget, Charge}
  alias AgenticAssistantPlatformVe.Providers.Model
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    :ok
  end

  test "different PostgreSQL connections contend for exactly one persistent paid flight" do
    Sandbox.unboxed_run(Repo, fn ->
      scope = scope_fixture()
      {:ok, budget} = LiveBudget.open(scope, "qa_live_#{System.unique_integer([:positive])}")

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: Ecto.UUID.generate(),
        provider: :openrouter,
        model: LiveBudget.model()
      }

      requests =
        for n <- 1..2 do
          {:ok, run} =
            Audit.start(scope, %{
              session_public_id: "chat_sess_live_race",
              turn_public_id: "chat_turn_live_race_#{n}",
              attempt: 1,
              config_hash: String.duplicate("d", 64)
            })

          {:ok, request} = Audit.reserve_request(scope, run.id, model, :answer)
          request
        end

      owner = self()

      tasks =
        for request <- requests do
          Task.async(fn ->
            Sandbox.unboxed_run(Repo, fn ->
              Repo.transaction(fn ->
                %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
                send(owner, {:paid_backend_ready, self(), backend})

                receive do
                  :go -> :ok
                after
                  2_000 -> flunk("paid barrier not released")
                end

                result = RequestAccounting.dispatched(scope, request.id, budget)
                send(owner, {:paid_claim, self(), result})

                if result == :ok do
                  receive do
                    :commit -> :ok
                  after
                    2_000 -> flunk("paid owner not released")
                  end
                end

                result
              end)
            end)
          end)
        end

      try do
        assert_receive {:paid_backend_ready, one, backend_one}, 2_000
        assert_receive {:paid_backend_ready, two, backend_two}, 2_000
        refute backend_one == backend_two
        send(one, :go)
        send(two, :go)
        assert_receive {:paid_claim, winner, :ok}, 2_000
        refute_receive {:paid_claim, _, _}, 100
        send(winner, :commit)
        assert_receive {:paid_claim, _, {:error, :accounting_unavailable}}, 2_000
        results = Enum.map(tasks, &Task.await(&1, 3_000))
        assert Enum.count(results, &(&1 == {:ok, :ok})) == 1
        assert {:ok, %{requests: 1, unresolved: 1}} = LiveBudget.status(scope, budget)
      after
        for task <- tasks do
          send(task.pid, :go)
          send(task.pid, :commit)
          if Process.alive?(task.pid), do: Task.await(task, 4_000)
        end

        Repo.delete_all(from(c in Charge, where: c.budget_id == ^budget.id), log: false)
        Repo.delete_all(from(b in Budget, where: b.id == ^budget.id), log: false)
        Repo.delete!(Tenants.get_tenant(scope.tenant_id), log: false)
      end
    end)
  end
end
