defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Conversations do
  @moduledoc "Staff-owned conversations and idempotent turns under current native authority."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Authorization,
    Content,
    Conversation,
    Message,
    Sessions
  }

  def show(ref, id, opts \\ []) do
    with {:ok, authority} <- Authorization.check(ref, opts),
         %Conversation{} = conversation <- owned(id, authority) do
      now = DateTime.utc_now()

      messages =
        Repo.all(
          from(m in Message,
            join: r in Run,
            on: m.run_id == r.id,
            where:
              m.conversation_id == ^conversation.id and m.content_expires_at > ^now and
                not is_nil(m.encrypted_content) and is_nil(r.parent_id),
            order_by: [desc: m.inserted_at],
            limit: 50,
            select: m
          ),
          log: false
        )

      messages =
        messages
        |> Enum.reverse()
        |> Enum.map(
          &%{
            id: &1.id,
            run_id: &1.run_id,
            role: &1.role,
            content: &1.encrypted_content,
            inserted_at: &1.inserted_at
          }
        )

      runs =
        Repo.all(
          from(r in Run,
            where: r.admin_conversation_id == ^conversation.id and is_nil(r.parent_id),
            order_by: [desc: r.inserted_at],
            limit: 20
          ),
          log: false
        )
        |> Enum.map(&projection/1)

      {:ok, %{conversation: %{id: conversation.id}, messages: messages, runs: runs}}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  def start_turn(ref, id, text, client_id, opts \\ [])

  def start_turn(ref, id, text, client_id, opts)
      when is_binary(text) and byte_size(text) in 1..16_000 do
    with true <- String.valid?(text) and String.trim(text) != "",
         {:ok, client_id} <- Ecto.UUID.cast(client_id),
         {:ok, authority} <- Authorization.check(ref, opts),
         %Conversation{} = conversation <- owned(id, authority) do
      content = Content.scrub(text, [authority.bearer, authority.integration.encrypted_token])

      Admission.transaction(fn now ->
        Scope.lock!({:tenant, authority.tenant_id})
        {session, _} = Sessions.locked_snapshot!(ref, ["ready"])
        existing = Repo.get(Message, client_id, log: false)

        if existing do
          unless existing.conversation_id == conversation.id and existing.role == "user" and
                   existing.encrypted_content == content,
                 do: Repo.rollback(:turn_conflict)

          run = Admission.get_locked!({:tenant, authority.tenant_id}, existing.run_id)

          unless run.admin_session_id == session.id and is_nil(run.parent_id),
            do: Repo.rollback(:not_found)

          projection(run)
        else
          run =
            case AgentRuntime.enqueue({:tenant, authority.tenant_id}, %{
                   profile: "admin",
                   admin_conversation_id: conversation.id,
                   authorization: authority
                 }) do
              {:ok, run} -> run
              {:error, reason} -> Repo.rollback(reason)
            end

          Repo.insert!(
            %Message{
              id: client_id,
              conversation_id: conversation.id,
              run_id: run.id,
              role: "user",
              encrypted_content: content,
              content_expires_at: DateTime.add(now, 30, :day)
            },
            log: false
          )

          projection(run)
        end
      end)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_admin_turn}
    end
  end

  def start_turn(_, _, _, _, _), do: {:error, :invalid_admin_turn}

  def run(ref, id, opts \\ []) do
    with {:ok, authority} <- Authorization.check(ref, opts),
         {:ok, id} <- Ecto.UUID.cast(id),
         %Run{} = run <-
           Repo.one(
             from(r in Run,
               where:
                 r.id == ^id and
                   r.tenant_id == ^authority.tenant_id and
                   r.admin_session_id == ^authority.session_id and is_nil(r.parent_id)
             ),
             log: false
           ) do
      {:ok, projection(run)}
    else
      {:error, :admin_authorization_required} = error -> error
      _ -> {:error, :not_found}
    end
  end

  def cancel(ref, id, opts \\ []) do
    with {:ok, authority} <- Authorization.check(ref, opts),
         {:ok, _} <- run(ref, id, opts),
         {:ok, run} <- AgentRuntime.cancel({:tenant, authority.tenant_id}, id) do
      {:ok, projection(run)}
    end
  end

  defp owned(id, authority) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      Repo.one(
        from(c in Conversation,
          where:
            c.id == ^id and c.tenant_id == ^authority.tenant_id and
              c.session_id == ^authority.session_id and c.status == "active"
        ),
        log: false
      )
    else
      _ -> nil
    end
  end

  def projection(run) do
    approval =
      Repo.one(
        from(a in AgenticAssistantPlatformVe.AgentRuntime.Admin.Approval,
          where:
            a.run_id == ^run.id and a.session_id == ^run.admin_session_id and
              a.status in ["pending", "approving", "rejecting"],
          order_by: [desc: a.inserted_at],
          limit: 1,
          select: %{id: a.id, status: a.status, expires_at: a.expires_at}
        ),
        log: false
      )

    effects =
      Repo.all(
        from(e in AgenticAssistantPlatformVe.AgentRuntime.Admin.Effect,
          where: e.run_id == ^run.id and e.status in ["dispatching", "unknown"],
          order_by: [asc: e.inserted_at],
          select: %{id: e.id, status: e.status}
        ),
        log: false
      )

    run
    |> Map.take([:id, :status, :terminal_reason, :inserted_at, :updated_at])
    |> Map.merge(%{approval: approval, effects: effects})
  end
end
