defmodule AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.Cycle do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:run_id, Ecto.UUID, autogenerate: false}
  schema "agent_memory_cycles" do
    field :tenant_id, :integer
    field :agent_memory_session_id, :integer
    field :source_event_ids, {:array, :integer}
    field :source_message_ids, {:array, :integer}
    field :input_hash, :binary
    field :policy_hash, :binary
    field :source_message_hash, :binary
    field :policy_version, :integer, default: 1
    field :phase, :string, default: "queued"
    field :derivation_attempt_id, :integer
    field :validation_attempt_id, :integer
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution do
  @moduledoc "Durable tenant-only background memory authority over one frozen source projection."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentMemory, AgentRuntime, Repo, Tenants}
  alias AgenticAssistantPlatformVe.AgentMemory.{Event, Session}
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.{MemoryDeriver, MemoryValidator}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, ContentLifetime, Limits, Run, Scope}
  alias __MODULE__.Cycle

  @projection [max_events: 24, max_input_tokens: 1_800, max_output_tokens: 900]
  @owned ~w(queued running awaiting_approval blocked_unknown)
  def projection_opts, do: @projection

  def enqueue(%Tenants.Scope{} = scope, %Session{} = memory) do
    Admission.transaction(fn now ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      unless AgentMemory.Deriver.enabled?(), do: Repo.rollback({:skip, :disabled})
      owner = {:tenant, scope.tenant_id}
      attrs = Scope.lock!(owner)
      memory = memory_session!(scope.tenant_id, memory.id)

      events =
        Repo.all(
          from(e in Event,
            where:
              e.tenant_id == ^scope.tenant_id and e.agent_memory_session_id == ^memory.id and
                e.chat_session_id == ^memory.chat_session_id and e.expires_at > ^now,
            order_by: [desc: e.inserted_at, desc: e.id],
            limit: 24
          ),
          log: false
        )
        |> Enum.reverse()
        |> MemoryDeriver.select_events(@projection)

      if events == [], do: Repo.rollback({:skip, :no_events})
      input_hash = MemoryDeriver.input_hash(events)
      policy_hash = policy_hash(scope, memory, events)

      prior =
        Repo.get_by(Cycle,
          agent_memory_session_id: memory.id,
          input_hash: input_hash,
          policy_hash: policy_hash
        )

      if prior do
        Repo.get!(Run, prior.run_id, log: false)
      else
        key = "memory:" <> Integer.to_string(memory.id)

        if Repo.exists?(from(r in Run, where: r.conversation_key == ^key and r.status in ^@owned),
             log: false
           ),
           do: Repo.rollback(:conversation_busy)

        if Repo.aggregate(
             from(r in Scope.owned_query(Run, owner),
               where: r.status == "queued" and is_nil(r.parent_id)
             ),
             :count,
             log: false
           ) >= Limits.get(:queue_roots), do: Repo.rollback(:queue_full)

        id = Ecto.UUID.generate()

        run =
          struct!(
            Run,
            Map.merge(attrs, %{
              id: id,
              root_id: id,
              purpose: "memory",
              content_expires_at:
                Enum.reduce(
                  events,
                  DateTime.add(now, 30, :day),
                  &AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.earliest(
                    &1.expires_at,
                    &2
                  )
                ),
              profile: "storefront",
              conversation_key: key,
              queued_until: DateTime.add(now, Limits.queue_ms("storefront"), :millisecond)
            })
          )
          |> Repo.insert!(log: false)

        message_ids = MemoryDeriver.source_message_ids(events)
        message_hash = source_message_hash!(scope.tenant_id, memory, message_ids, now)

        Repo.insert!(
          %Cycle{
            run_id: id,
            tenant_id: scope.tenant_id,
            agent_memory_session_id: memory.id,
            input_hash: input_hash,
            policy_hash: policy_hash,
            source_message_hash: message_hash,
            source_event_ids: MemoryDeriver.source_event_ids(events),
            source_message_ids: message_ids
          },
          log: false
        )

        # Establish complete provenance before the job can become visible.
        authorize!(run, now)
        AgentRuntime.enqueue_job!(run)
        run
      end
    end)
    |> case do
      {:error, {:skip, reason}} -> {:skip, reason}
      other -> other
    end
  end

  def context(lease), do: Admission.with_lease(lease, &authorize!/2)

  @doc false
  def start_phase(lease, scope, memory, request, attrs) do
    Admission.with_lease(lease, fn run, now ->
      current = authorize!(run, now)
      ensure_request!(current, scope, memory, request, attrs)

      digest =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary(
            {Enum.map(request.messages, &{&1.role, &1.content}), request.max_output_tokens,
             request.metadata["response_format"]}
          )
        )
        |> Base.encode16(case: :lower)

      old =
        Repo.get_by(AgentMemory.ReasoningAttempt,
          agent_run_id: run.id,
          attempt_type: attrs.attempt_type
        )

      if old do
        unless old.schema_hash == attrs.schema_hash and old.input_hash == attrs.input_hash and
                 old.metadata["native_material_hash"] == digest,
               do: Repo.rollback(:memory_binding_unavailable)

        old
      else
        phase = attrs.attempt_type

        if phase == "memory_validation" and is_nil(current.cycle.derivation_attempt_id),
          do: Repo.rollback(:memory_binding_unavailable)

        attrs =
          attrs
          |> Map.merge(%{
            agent_run_id: run.id,
            agent_invocation_id: Ecto.UUID.generate(),
            expires_at: DateTime.truncate(run.content_expires_at, :second)
          })
          |> Map.update(
            :metadata,
            %{"native_material_hash" => digest},
            &Map.put(&1, "native_material_hash", digest)
          )

        case AgentMemory.ReasoningAttempts.create_started(scope, memory, attrs) do
          {:ok, attempt} ->
            field =
              if phase == "memory_derivation",
                do: :derivation_attempt_id,
                else: :validation_attempt_id

            current.cycle
            |> Ecto.Changeset.change(%{field => attempt.id, :phase => phase})
            |> Repo.update!(log: false)

            attempt

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end
    end)
  end

  @doc false
  def finish_cycle!(current, validation_attempt) do
    unless current.cycle.validation_attempt_id == validation_attempt.id and
             validation_attempt.agent_run_id == current.run.id,
           do: Repo.rollback(:memory_binding_unavailable)

    current.cycle |> Ecto.Changeset.change(phase: "completed") |> Repo.update!(log: false)
  end

  @doc false
  def authorize!(
        %Run{
          purpose: "memory",
          profile: "storefront",
          profile_version: 1,
          tenant_id: tenant_id,
          organization_id: nil,
          parent_id: nil,
          chat_session_id: nil
        } = run,
        now
      )
      when is_integer(tenant_id) do
    cycle =
      Repo.get_by(Cycle, run_id: run.id, tenant_id: tenant_id, policy_version: 1) ||
        Repo.rollback(:memory_binding_unavailable)

    memory =
      memory_session!(tenant_id, cycle.agent_memory_session_id, :memory_binding_unavailable)

    scope = Tenants.get_tenant!(tenant_id) |> Tenants.scope_for_tenant()

    events =
      Repo.all(
        from(e in Event,
          where:
            e.tenant_id == ^tenant_id and e.agent_memory_session_id == ^memory.id and
              e.chat_session_id == ^memory.chat_session_id and e.id in ^cycle.source_event_ids and
              e.expires_at > ^now,
          order_by: [asc: e.inserted_at, asc: e.id],
          lock: "FOR SHARE"
        ),
        log: false
      )

    selected = MemoryDeriver.select_events(events, @projection)

    unless length(events) == length(cycle.source_event_ids) and
             MemoryDeriver.source_event_ids(selected) == cycle.source_event_ids and
             MemoryDeriver.input_hash(selected) == cycle.input_hash and
             policy_hash(scope, memory, selected) == cycle.policy_hash,
           do: Repo.rollback(:memory_sources_unavailable)

    message_ids = MemoryDeriver.source_message_ids(selected)

    unless message_ids == cycle.source_message_ids and message_ids != [],
      do: Repo.rollback(:memory_sources_unavailable)

    unless is_binary(cycle.source_message_hash) and
             source_message_hash!(tenant_id, memory, message_ids, now) ==
               cycle.source_message_hash,
           do: Repo.rollback(:memory_sources_unavailable)

    # These source rows are already locked above. Preserve their original hash
    # projection while carrying exact temporal authority through later waits.
    message_expiry =
      Repo.one!(
        from(m in AgenticAssistantPlatformVe.Chat.Message,
          where:
            m.tenant_id == ^tenant_id and m.chat_session_id == ^memory.chat_session_id and
              m.id in ^message_ids,
          select: min(m.retention_until)
        ),
        log: false
      )

    authority_expiry =
      Enum.reduce(selected, message_expiry, &ContentLifetime.earliest(&1.expires_at, &2))

    %{
      run: run,
      cycle: cycle,
      scope: scope,
      memory_session: memory,
      events: selected,
      authority_expires_at: authority_expiry
    }
  end

  def authorize!(_, _), do: Repo.rollback(:memory_binding_unavailable)

  @doc false
  def ensure_request!(current, scope, memory, request, attrs) do
    unless scope.tenant_id == current.scope.tenant_id and memory.id == current.memory_session.id and
             request.tenant_scope.tenant_id == current.scope.tenant_id and
             request.session_public_id == current.memory_session.session_key and
             attrs.source_event_ids == current.cycle.source_event_ids and
             attrs.source_message_ids == current.cycle.source_message_ids and
             attrs.attempt_type in ["memory_derivation", "memory_validation"],
           do: Repo.rollback(:memory_binding_unavailable)

    :ok
  end

  @doc false
  def candidate_sources!(current, candidates) do
    by_id = Map.new(current.events, &{&1.id, &1})

    Enum.each(candidates, fn candidate ->
      events = List.wrap(candidate["source_event_ids"])
      messages = List.wrap(candidate["source_message_ids"])

      own_messages =
        Enum.flat_map(events, fn id ->
          case by_id[id] do
            nil -> []
            e -> e.source_message_ids
          end
        end)

      unless events != [] and messages != [] and Enum.all?(events, &Map.has_key?(by_id, &1)) and
               Enum.all?(messages, &(&1 in own_messages)),
             do: Repo.rollback(:memory_sources_unavailable)
    end)

    :ok
  end

  defp memory_session!(tenant_id, id, reason \\ :not_found) do
    memory =
      Repo.one(
        from(s in Session,
          where: s.id == ^id and s.tenant_id == ^tenant_id and s.status in ["active", "closed"],
          lock: "FOR SHARE"
        ),
        log: false
      ) || Repo.rollback(reason)

    unless Repo.exists?(
             from(s in AgenticAssistantPlatformVe.Chat.Session,
               where:
                 s.id == ^memory.chat_session_id and s.tenant_id == ^tenant_id and
                   is_nil(s.organization_id)
             ),
             log: false
           ),
           do: Repo.rollback(reason)

    memory
  end

  defp policy_hash(scope, memory, events) do
    {:ok, request} = MemoryDeriver.build_request(scope, memory, events, @projection)

    :crypto.hash(
      :sha256,
      :erlang.term_to_binary(
        {1, @projection, Enum.map(request.messages, &{&1.role, &1.content}),
         request.metadata["response_format"], MemoryValidator.policy_hash()}
      )
    )
  end

  defp source_message_hash!(tenant_id, memory, ids, now) do
    messages =
      Repo.all(
        from(m in AgenticAssistantPlatformVe.Chat.Message,
          where:
            m.tenant_id == ^tenant_id and m.chat_session_id == ^memory.chat_session_id and
              m.id in ^ids and m.retention_until > ^now,
          order_by: [asc: m.id],
          select: {m.id, m.role, m.sequence, m.content_hash, m.content_redacted},
          lock: "FOR SHARE"
        ),
        log: false
      )

    unless Enum.map(messages, &elem(&1, 0)) == Enum.sort(ids),
      do: Repo.rollback(:memory_sources_unavailable)

    :crypto.hash(:sha256, :erlang.term_to_binary(messages))
  end
end
