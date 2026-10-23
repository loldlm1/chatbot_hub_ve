defmodule AgenticAssistantPlatformVe.AgentMemory.SourceEligibility do
  @moduledoc "Current source eligibility for local deterministic memory copies."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentMemory.{Conclusion, Event, Observation, SessionSummary}

  def eligible(query) do
    now = DateTime.utc_now(:second)

    from(row in query,
      where:
        row.expires_at > ^now or
          (is_nil(row.expires_at) and row.retention_policy == "durable_memory")
    )
  end

  @doc false
  def lock!(scope, memory, rows) do
    rows
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(& &1.__struct__)
    |> Enum.sort_by(fn {schema, _} -> schema end)
    |> Enum.each(fn {schema, expected} ->
      unless schema in [Conclusion, Event, Observation, SessionSummary],
        do: Repo.rollback(:memory_sources_unavailable)

      ids = Enum.map(expected, & &1.id)

      current =
        from(row in schema,
          where:
            row.tenant_id == ^scope.tenant_id and row.agent_memory_session_id == ^memory.id and
              row.chat_session_id == ^memory.chat_session_id and row.id in ^ids,
          order_by: [asc: row.id],
          lock: "FOR SHARE"
        )
        |> eligible()
        |> Repo.all(log: false)

      expected = Map.new(expected, &{&1.id, signature(&1)})

      unless length(current) == map_size(expected) and
               Enum.all?(current, &(signature(&1) == expected[&1.id])),
             do: Repo.rollback(:memory_sources_unavailable)
    end)

    :ok
  end

  defp signature(row), do: row |> Map.from_struct() |> Map.drop([:inserted_at, :updated_at])
end
