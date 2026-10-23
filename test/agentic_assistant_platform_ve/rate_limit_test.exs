defmodule AgenticAssistantPlatformVe.RateLimitTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.RateLimit

  test "independent PostgreSQL connections atomically share a ceiling" do
    key = "owned-rate-proof:" <> Ecto.UUID.generate()

    digest =
      :crypto.mac(
        :hmac,
        :sha256,
        Application.fetch_env!(:agentic_assistant_platform_ve, :token_digest_secret),
        :erlang.term_to_binary({key, 60_000})
      )

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        Repo.query!("DELETE FROM rate_limit_counters WHERE key = $1", [digest], log: false)
      end)
    end)

    # Keep this race in one explicit test window even across a wall-clock minute boundary.
    Task.async(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
        assert {:allow, _} = RateLimit.hit_many([{key, 60_000, 6}])

        Repo.query!(
          "UPDATE rate_limit_counters SET expires_at = (clock_timestamp() AT TIME ZONE 'UTC') + interval '1 hour' WHERE key = $1",
          [digest],
          log: false
        )
      end)
    end)
    |> Task.await()

    results =
      1..12
      |> Task.async_stream(
        fn _ ->
          Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()", [], log: false)
            {pid, RateLimit.hit_many([{key, 60_000, 6}])}
          end)
        end,
        max_concurrency: 4,
        timeout: 10_000
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert length(Enum.uniq_by(results, &elem(&1, 0))) >= 2
    assert Enum.count(results, &match?({_, {:allow, _}}, &1)) == 5
    assert Enum.count(results, &match?({_, {:deny, _}}, &1)) == 7
  end

  test "expired shared counter identities are pruned and multiple dimensions are atomic" do
    first = "owned-prune:" <> Ecto.UUID.generate()
    second = "owned-prune:" <> Ecto.UUID.generate()
    assert {:allow, _} = RateLimit.hit_many([{first, 60_000, 1}])
    assert {:deny, _} = RateLimit.hit_many([{first, 60_000, 1}, {second, 60_000, 1}])
    assert {:allow, _} = RateLimit.hit_many([{second, 60_000, 1}])
    assert {:ok, 0} = RateLimit.prune()

    Repo.query!(
      "UPDATE rate_limit_counters SET expires_at = (clock_timestamp() AT TIME ZONE 'UTC') - interval '1 second'",
      [],
      log: false
    )

    assert {:ok, 2} = RateLimit.prune()
    assert {:allow, _} = RateLimit.hit_many([{first, 60_000, 1}])
  end
end
