defmodule AgenticAssistantPlatformVe.Operations.OwnerActivity do
  @moduledoc "Bounded content-free activity projections for an already authorized store."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}
  alias AgenticAssistantPlatformVe.Audit.Event
  alias AgenticAssistantPlatformVe.Usage.DailyRollup

  @statuses ~w(reserved dispatched completed failed cancelled ambiguous)
  @actions %{
    "owner.store.created" => "Store created",
    "owner.store.updated" => "Store updated",
    "owner.expertise.updated" => "Expertise updated",
    "owner.organization.created" => "Organization created",
    "owner.organization.assigned" => "Organization assigned",
    "owner.origin.added" => "Origin added",
    "owner.origin.disabled" => "Origin disabled",
    "owner.key.created" => "Key created",
    "owner.key.rotated" => "Key rotated",
    "owner.key.revoked" => "Key revoked"
  }

  def read(tenant, store, params) do
    with true <-
           is_map(params) and
             Map.keys(params) -- ~w(status purpose from to cursor audit_cursor) == [] and
             Enum.all?(params, fn {_key, value} -> is_binary(value) end),
         status when status in ["" | @statuses] <- Map.get(params, "status", ""),
         purpose when purpose in ["", "answer", "summary"] <- Map.get(params, "purpose", ""),
         {:ok, first} <-
           Date.from_iso8601(
             Map.get(params, "from", Date.to_iso8601(Date.add(Date.utc_today(), -29)))
           ),
         {:ok, last} <-
           Date.from_iso8601(Map.get(params, "to", Date.to_iso8601(Date.utc_today()))),
         true <- Date.diff(last, first) in 0..30 and Date.compare(last, Date.utc_today()) != :gt,
         {:ok, before_request} <- request_cursor(params["cursor"]),
         {:ok, before_audit} <- audit_cursor(params["audit_cursor"]) do
      start_at = DateTime.new!(first, ~T[00:00:00], "Etc/UTC")
      end_at = DateTime.new!(Date.add(last, 1), ~T[00:00:00], "Etc/UTC")

      requests =
        from(r in RunRequest,
          join: run in Run,
          on: run.id == r.run_id,
          where: r.tenant_id == ^tenant.id and run.tenant_id == ^tenant.id,
          where: r.inserted_at >= ^start_at and r.inserted_at < ^end_at,
          order_by: [desc: r.inserted_at, desc: r.id],
          limit: 51,
          select:
            map(r, [
              :id,
              :provider,
              :model,
              :actual_model,
              :purpose,
              :status,
              :input_tokens,
              :output_tokens,
              :total_tokens,
              :provider_cost,
              :cost_currency,
              :inserted_at,
              :duration_ms
            ])
        )
        |> filter(:status, status)
        |> filter(:purpose, purpose)
        |> before_request(before_request)
        |> Repo.all()

      audit =
        from(e in Event,
          where:
            e.tenant_id == ^tenant.id and e.inserted_at >= ^start_at and e.inserted_at < ^end_at,
          order_by: [desc: e.id],
          limit: 51,
          select: map(e, [:id, :action, :metadata, :inserted_at])
        )
        |> before_audit(before_audit)
        |> Repo.all()

      usage =
        Repo.all(
          from(u in DailyRollup,
            where: u.tenant_id == ^tenant.id and u.date >= ^first and u.date <= ^last,
            group_by: u.date,
            order_by: [desc: u.date],
            limit: 31,
            select: %{
              date: u.date,
              event_count: sum(u.event_count),
              message_count: sum(u.message_count),
              retrieval_count: sum(u.retrieval_count),
              integration_event_count: sum(u.integration_event_count)
            }
          )
        )

      {:ok,
       %{
         store: store,
         requests: requests |> Enum.take(50) |> Enum.map(&receipt/1),
         next_cursor: if(length(requests) > 50, do: encode_cursor(Enum.at(requests, 49))),
         audit: audit |> Enum.take(50) |> Enum.map(&audit_dto/1),
         next_audit_cursor:
           if(length(audit) > 50,
             do: audit |> Enum.at(49) |> Map.fetch!(:id) |> Integer.to_string()
           ),
         usage: Enum.map(usage, &Map.update!(&1, :date, fn date -> Date.to_iso8601(date) end)),
         quota: nil,
         filters: %{
           status: status,
           purpose: purpose,
           from: Date.to_iso8601(first),
           to: Date.to_iso8601(last)
         }
       }}
    else
      _ -> {:error, :invalid_request}
    end
  end

  defp filter(query, _, ""), do: query
  defp filter(query, name, value), do: where(query, [r], field(r, ^name) == ^value)
  defp before_request(query, nil), do: query

  defp before_request(query, {at, id}),
    do: where(query, [r], r.inserted_at < ^at or (r.inserted_at == ^at and r.id < ^id))

  defp before_audit(query, nil), do: query
  defp before_audit(query, id), do: where(query, [e], e.id < ^id)

  defp request_cursor(nil), do: {:ok, nil}

  defp request_cursor(value) when is_binary(value) and byte_size(value) <= 256 do
    with {:ok, decoded} <- Base.url_decode64(value, padding: false),
         {:ok, %{"at" => at, "id" => id} = data}
         when map_size(data) == 2 and is_binary(at) and is_binary(id) <- Jason.decode(decoded),
         {:ok, at, _} <- DateTime.from_iso8601(at),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {at, id}}
    else
      _ -> {:error, :invalid_request}
    end
  end

  defp request_cursor(_), do: {:error, :invalid_request}

  defp audit_cursor(nil), do: {:ok, nil}

  defp audit_cursor(value) when is_binary(value) and byte_size(value) <= 20 do
    case Integer.parse(value) do
      {id, ""} when id > 0 and id <= 9_223_372_036_854_775_807 -> {:ok, id}
      _ -> {:error, :invalid_request}
    end
  end

  defp audit_cursor(_), do: {:error, :invalid_request}

  defp encode_cursor(row),
    do:
      %{"at" => DateTime.to_iso8601(row.inserted_at), "id" => row.id}
      |> Jason.encode!()
      |> Base.url_encode64(padding: false)

  defp receipt(row),
    do:
      Map.update!(row, :provider_cost, fn
        nil -> nil
        value -> Decimal.to_string(value, :normal)
      end)

  defp audit_dto(row) do
    outcome =
      if row.metadata["outcome"] in ~w(succeeded failed denied),
        do: row.metadata["outcome"],
        else: "recorded"

    %{
      id: row.id,
      action: Map.get(@actions, row.action, "Recorded event"),
      outcome: outcome,
      inserted_at: row.inserted_at
    }
  end
end
