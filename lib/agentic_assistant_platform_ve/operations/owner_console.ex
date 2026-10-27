defmodule AgenticAssistantPlatformVe.Operations.OwnerConsole do
  @moduledoc "Fresh owner authorization and bounded, closed console projections."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Accounts, Repo}
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  def authorize_owner(id) when is_integer(id) do
    case Accounts.get_user(id) do
      %{role: "owner", status: "active"} = owner -> {:ok, owner}
      _ -> {:error, :forbidden}
    end
  end

  def authorize_owner(_), do: {:error, :forbidden}

  def list_stores(owner_id, params \\ %{}) do
    with {:ok, _} <- authorize_owner(owner_id),
         true <- Map.keys(params) -- ["q", "cursor"] == [],
         q when is_binary(q) and byte_size(q) <= 160 <- Map.get(params, "q", ""),
         {:ok, cursor} <- cursor(Map.get(params, "cursor")) do
      rows =
        Repo.all(
          from t in Tenant,
            where: t.id > ^cursor and ilike(t.name, ^("%" <> q <> "%")),
            order_by: [asc: t.id],
            limit: 51,
            select: %{id: t.id, public_id: t.public_id, name: t.name, status: t.status}
        )

      page = Enum.take(rows, 50)

      next =
        if length(rows) > 50, do: page |> List.last() |> Map.fetch!(:id) |> Integer.to_string()

      {:ok, %{stores: Enum.map(page, &Map.delete(&1, :id)), q: q, next_cursor: next}}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_request}
    end
  end

  defp cursor(nil), do: {:ok, 0}

  defp cursor(value) when is_binary(value) and byte_size(value) <= 20 do
    case Integer.parse(value) do
      {id, ""} when id >= 0 and id <= 9_223_372_036_854_775_807 -> {:ok, id}
      _ -> {:error, :invalid_request}
    end
  end

  defp cursor(_), do: {:error, :invalid_request}
end
