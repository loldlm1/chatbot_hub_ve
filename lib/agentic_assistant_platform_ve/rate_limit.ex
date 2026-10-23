defmodule AgenticAssistantPlatformVe.RateLimit do
  use Hammer, backend: :ets
  alias AgenticAssistantPlatformVe.Repo

  @doc "Atomically enforces independent shared ceilings; unavailable storage denies admission."
  def hit_many(buckets) when is_list(buckets) and length(buckets) in 1..8 do
    secret = Application.fetch_env!(:agentic_assistant_platform_ve, :token_digest_secret)

    prepared =
      Enum.map(buckets, fn {key, scale, limit} ->
        unless is_binary(key) and byte_size(key) <= 4096 and is_integer(scale) and
                 scale in 1..3_600_000 and
                 is_integer(limit) and limit in 1..1_000_000,
               do: raise(ArgumentError, "invalid rate limit")

        digest = :crypto.mac(:hmac, :sha256, secret, :erlang.term_to_binary({key, scale}))
        {digest, scale, limit}
      end)
      |> Enum.sort()

    result =
      Repo.transaction(fn ->
        %{rows: [[now]]} = Repo.query!("SELECT clock_timestamp()", [], log: false)

        Enum.reduce(prepared, 0, fn {key, scale, limit}, total ->
          expires =
            DateTime.from_unix!(
              div(DateTime.to_unix(now, :millisecond), scale) * scale + scale,
              :millisecond
            )

          %{rows: [[count, until]]} =
            Repo.query!(
              """
              INSERT INTO rate_limit_counters (key, hits, expires_at) VALUES ($1, 1, $2)
              ON CONFLICT (key) DO UPDATE SET
                hits = CASE WHEN rate_limit_counters.expires_at <= $3 THEN 1 ELSE rate_limit_counters.hits + 1 END,
                expires_at = CASE WHEN rate_limit_counters.expires_at <= $3 THEN $2 ELSE rate_limit_counters.expires_at END
              RETURNING hits, expires_at
              """,
              [key, expires, now],
              log: false
            )

          if count > limit,
            do: Repo.rollback({:rate_limited, max(DateTime.diff(until, now, :millisecond), 1)})

          max(total, count)
        end)
      end)

    case result do
      {:ok, count} -> {:allow, count}
      {:error, {:rate_limited, retry}} -> {:deny, retry}
      _ -> {:deny, 60_000}
    end
  rescue
    _exception -> {:deny, 60_000}
  catch
    :exit, _ -> {:deny, 60_000}
  end

  def hit_many(_), do: {:deny, 60_000}

  @doc false
  def prune do
    %{num_rows: count} =
      Repo.query!(
        """
        DELETE FROM rate_limit_counters WHERE key IN (
          SELECT key FROM rate_limit_counters WHERE expires_at <= (clock_timestamp() AT TIME ZONE 'UTC')
          ORDER BY expires_at LIMIT 1000 FOR UPDATE SKIP LOCKED
        )
        """,
        [],
        log: false
      )

    {:ok, count}
  end
end
