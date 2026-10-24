defmodule AgenticAssistantPlatformVe.AgentRuntime.Scope do
  @moduledoc false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants.Tenant, Organizations.Organization}

  def lock!({:tenant, id}) when is_integer(id) and id > 0 do
    active!(from(t in Tenant, where: t.id == ^id and t.status == "active"))
    %{tenant_id: id, organization_id: nil}
  end

  def lock!({:organization, id}) when is_integer(id) and id > 0 do
    active!(from(o in Organization, where: o.id == ^id and o.status == "active"))
    %{tenant_id: nil, organization_id: id}
  end

  def lock!(_), do: Repo.rollback(:scope_unavailable)

  def owned_query(query, {:tenant, id}) when is_integer(id),
    do: from(r in query, where: r.tenant_id == ^id and is_nil(r.organization_id))

  def owned_query(query, {:organization, id}) when is_integer(id),
    do: from(r in query, where: r.organization_id == ^id and is_nil(r.tenant_id))

  def owned_query(query, _), do: from(r in query, where: false)

  def of(%{tenant_id: id, organization_id: nil}) when is_integer(id), do: {:tenant, id}
  def of(%{organization_id: id, tenant_id: nil}) when is_integer(id), do: {:organization, id}

  def session!(scope, id, now) do
    sessions = owned_query(AgenticAssistantPlatformVe.Chat.Session, scope)

    session =
      Repo.one(
        from(s in sessions,
          where: s.id == ^id and s.status == "active" and s.expires_at > ^now,
          lock: "FOR SHARE"
        ),
        log: false
      ) || Repo.rollback(:scope_unavailable)

    if session.assistant_id do
      assistants = owned_query(AgenticAssistantPlatformVe.Assistants.Assistant, scope)

      unless Repo.one(
               from(a in assistants,
                 where: a.id == ^session.assistant_id and a.status == "active",
                 select: a.id,
                 lock: "FOR SHARE"
               ),
               log: false
             ),
             do: Repo.rollback(:scope_unavailable)
    end

    session
  end

  def run!(run, now) do
    memory_deadlines =
      if run.purpose == "memory" do
        current = AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.authorize!(run, now)
        [{:memory_sources_unavailable, current.authority_expires_at}]
      else
        []
      end

    chat_deadlines =
      cond do
        run.chat_turn_id ->
          session = AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.authorize!(run, now)
          [{:scope_unavailable, session.expires_at}]

        run.chat_session_id ->
          session = session!(of(run), run.chat_session_id, now)
          [{:scope_unavailable, session.expires_at}]

        true ->
          []
      end

    admin_deadlines =
      if run.profile == "admin" and run.purpose in ["chat", "child"] do
        session =
          AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions.local!(
            run.admin_session_id,
            run.tenant_id,
            now
          )

        unless Repo.exists?(
                 from(c in AgenticAssistantPlatformVe.AgentRuntime.Admin.Conversation,
                   where:
                     c.id == ^run.admin_conversation_id and c.session_id == ^run.admin_session_id and
                       c.tenant_id == ^run.tenant_id and c.status == "active"
                 ),
                 log: false
               ),
               do: Repo.rollback(:admin_authorization_required)

        [
          {:admin_authorization_required, session.expires_at},
          {:admin_authorization_required, session.grant_expires_at}
        ]
      else
        []
      end

    if is_nil(run.chat_session_id) and is_nil(run.admin_conversation_id) and
         run.purpose in ["chat", "child"],
       do: Repo.rollback(:scope_unavailable)

    memory_deadlines ++ chat_deadlines ++ admin_deadlines
  end

  defp active!(query) do
    unless Repo.one(from(r in query, select: r.id, lock: "FOR SHARE"), log: false),
      do: Repo.rollback(:scope_unavailable)
  end
end
