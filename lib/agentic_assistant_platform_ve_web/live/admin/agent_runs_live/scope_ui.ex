defmodule AgenticAssistantPlatformVeWeb.Admin.AgentRunsLive.ScopeUI do
  @moduledoc false
  alias AgenticAssistantPlatformVe.{Tenants, Organizations}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections

  def owner(session) do
    case Connections.owner_session(session["operator_token"]) do
      {:ok, ref} -> ref
      _ -> nil
    end
  end

  def choices do
    Enum.map(Tenants.list_tenants(), &{"Tenant · #{&1.name}", "tenant:#{&1.id}"}) ++
      Enum.map(
        Organizations.list_organizations(),
        &{"Organization · #{&1.name}", "organization:#{&1.id}"}
      )
  end

  def parse(value) when is_binary(value) do
    case String.split(value, ":", parts: 2) do
      [kind, id] when kind in ["tenant", "organization"] ->
        case Integer.parse(id) do
          {id, ""} when id > 0 ->
            {:ok, {if(kind == "tenant", do: :tenant, else: :organization), id}}

          _ ->
            :error
        end

      _ ->
        :error
    end
  end

  def parse(_), do: :error
end
