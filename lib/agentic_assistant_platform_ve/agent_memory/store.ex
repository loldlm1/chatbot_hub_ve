defmodule AgenticAssistantPlatformVe.AgentMemory.Store do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.ContextManifest
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_limit 50

  def upsert_peer(%Scope{} = scope, attrs) do
    attrs =
      Peer
      |> scoped_attrs(attrs, scope)
      |> Map.update(:metadata, %{}, &safe_map/1)

    %Peer{}
    |> Peer.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:peer_type, :display_label, :metadata, :updated_at]},
      conflict_target: [:tenant_id, :peer_key],
      returning: true
    )
  end

  def upsert_session(%Scope{} = scope, %ChatSession{} = chat_session, attrs \\ %{}) do
    with :ok <- ensure_chat_session(scope, chat_session) do
      attrs =
        MemorySession
        |> scoped_attrs(attrs, scope)
        |> Map.merge(%{
          chat_session_id: chat_session.id,
          session_key: fetch_attr(attrs, :session_key, chat_session.public_id),
          status: fetch_attr(attrs, :status, chat_session.status),
          metadata: safe_map(fetch_attr(attrs, :metadata, %{}))
        })

      %MemorySession{}
      |> MemorySession.changeset(attrs)
      |> Repo.insert(
        on_conflict: {:replace, [:status, :metadata, :updated_at]},
        conflict_target: [:tenant_id, :chat_session_id],
        returning: true
      )
    end
  end

  def get_session(%Scope{} = scope, id) when is_integer(id) do
    Repo.get_by(MemorySession, id: id, tenant_id: scope.tenant_id)
  end

  def get_session(%Scope{}, _id), do: nil

  def get_session_by_chat_session(%Scope{} = scope, %ChatSession{} = chat_session) do
    case ensure_chat_session(scope, chat_session) do
      :ok ->
        Repo.get_by(MemorySession, tenant_id: scope.tenant_id, chat_session_id: chat_session.id)

      {:error, :not_found} ->
        nil
    end
  end

  def append_event(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_optional_owned_id(scope, attrs, :agent_memory_peer_id, Peer),
         :ok <-
           ensure_optional_owned_id(
             scope,
             attrs,
             :source_message_id,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <-
           ensure_optional_owned_id(
             scope,
             attrs,
             :chat_turn_id,
             AgenticAssistantPlatformVe.Chat.Turn
           ),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ) do
      attrs =
        Event
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> Map.update(:payload, %{}, &safe_map/1)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %Event{}
      |> Event.changeset(attrs)
      |> Repo.insert(
        on_conflict: :nothing,
        conflict_target: [:tenant_id, :event_key],
        returning: true
      )
      |> case do
        {:ok, %Event{id: nil}} ->
          {:ok, Repo.get_by!(Event, tenant_id: scope.tenant_id, event_key: attrs.event_key)}

        result ->
          result
      end
    end
  end

  def create_reasoning_attempt(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_native_reasoning_binding(scope, memory_session, attrs),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_event_ids, Event) do
      attrs =
        ReasoningAttempt
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> Map.update(:sanitized_output, %{}, &safe_map/1)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %ReasoningAttempt{}
      |> ReasoningAttempt.changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_observation(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_optional_owned_id(scope, attrs, :observer_peer_id, Peer),
         :ok <- ensure_optional_owned_id(scope, attrs, :observed_peer_id, Peer),
         :ok <- ensure_optional_owned_id(scope, attrs, :source_event_id, Event),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_event_ids, Event) do
      attrs =
        Observation
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %Observation{}
      |> Observation.changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_conclusion(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_optional_owned_id(scope, attrs, :observer_peer_id, Peer),
         :ok <- ensure_optional_owned_id(scope, attrs, :observed_peer_id, Peer),
         :ok <- ensure_optional_owned_id(scope, attrs, :reasoning_attempt_id, ReasoningAttempt),
         :ok <- ensure_optional_owned_id(scope, attrs, :source_observation_id, Observation),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_event_ids, Event),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_observation_ids, Observation) do
      attrs =
        Conclusion
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> put_conclusion_perspective(scope)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %Conclusion{}
      |> Conclusion.changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_peer_card(%Scope{} = scope, attrs) do
    with :ok <- ensure_required_owned_id(scope, attrs, :observer_peer_id, Peer),
         :ok <- ensure_required_owned_id(scope, attrs, :observed_peer_id, Peer),
         :ok <- ensure_optional_owned_id(scope, attrs, :chat_session_id, ChatSession),
         :ok <- ensure_optional_owned_id(scope, attrs, :source_observation_id, Observation),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_observation_ids, Observation) do
      attrs =
        PeerCard
        |> scoped_attrs(attrs, scope)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %PeerCard{}
      |> PeerCard.changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_session_summary(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_optional_owned_id(scope, attrs, :reasoning_attempt_id, ReasoningAttempt),
         :ok <-
           ensure_optional_owned_ids(
             scope,
             attrs,
             :source_message_ids,
             AgenticAssistantPlatformVe.Chat.Message
           ),
         :ok <- ensure_optional_owned_ids(scope, attrs, :source_event_ids, Event) do
      attrs =
        SessionSummary
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %SessionSummary{}
      |> SessionSummary.changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_context_manifest(%Scope{} = scope, %MemorySession{} = memory_session, attrs) do
    with :ok <- ensure_memory_session(scope, memory_session),
         :ok <- ensure_optional_owned_id(scope, attrs, :reasoning_attempt_id, ReasoningAttempt) do
      attrs =
        ContextManifest
        |> scoped_session_attrs(attrs, scope, memory_session)
        |> Map.update(:source_token_counts, %{}, &safe_map/1)
        |> Map.update(:omissions, %{}, &safe_map/1)
        |> Map.update(:metadata, %{}, &safe_map/1)

      %ContextManifest{}
      |> ContextManifest.changeset(attrs)
      |> Repo.insert()
    end
  end

  def list_events(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      Event
      |> where([event], event.tenant_id == ^scope.tenant_id)
      |> where([event], event.agent_memory_session_id == ^memory_session.id)
      |> where([event], event.expires_at > ^DateTime.utc_now(:second))
      |> order_by([event], asc: event.inserted_at, asc: event.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def list_observations(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      Observation
      |> where([observation], observation.tenant_id == ^scope.tenant_id)
      |> where([observation], observation.agent_memory_session_id == ^memory_session.id)
      |> AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.eligible()
      |> maybe_filter(:status, Keyword.get(opts, :status))
      |> order_by([observation], desc: observation.inserted_at, desc: observation.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def list_conclusions(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      Conclusion
      |> where([conclusion], conclusion.tenant_id == ^scope.tenant_id)
      |> where([conclusion], conclusion.agent_memory_session_id == ^memory_session.id)
      |> AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.eligible()
      |> maybe_filter(:status, Keyword.get(opts, :status))
      |> order_by([conclusion], desc: conclusion.inserted_at, desc: conclusion.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def list_session_summaries(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      SessionSummary
      |> where([summary], summary.tenant_id == ^scope.tenant_id)
      |> where([summary], summary.agent_memory_session_id == ^memory_session.id)
      |> AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.eligible()
      |> maybe_filter(:status, Keyword.get(opts, :status))
      |> maybe_filter(:summary_type, Keyword.get(opts, :summary_type))
      |> order_by([summary], desc: summary.source_end_sequence, desc: summary.inserted_at)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def list_peer_cards(%Scope{} = scope, %Peer{} = observed_peer, opts \\ []) do
    with :ok <- ensure_peer(scope, observed_peer) do
      PeerCard
      |> where([card], card.tenant_id == ^scope.tenant_id)
      |> where([card], card.observed_peer_id == ^observed_peer.id)
      |> AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.eligible()
      |> maybe_filter(:status, Keyword.get(opts, :status, "active"))
      |> maybe_filter(:entry_type, Keyword.get(opts, :entry_type))
      |> order_by([card], asc: card.entry_type, asc: card.position, asc: card.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def list_context_manifests(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session) do
      ContextManifest
      |> where([manifest], manifest.tenant_id == ^scope.tenant_id)
      |> where([manifest], manifest.agent_memory_session_id == ^memory_session.id)
      |> AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.eligible()
      |> maybe_filter(:manifest_type, Keyword.get(opts, :manifest_type))
      |> order_by([manifest], desc: manifest.inserted_at, desc: manifest.id)
      |> limit(^limit_option(opts))
      |> Repo.all()
    end
  end

  def prune_expired(%Scope{} = scope, now \\ DateTime.utc_now(:second)) do
    %{
      events: prune_schema(scope, Event, now),
      observations: prune_schema(scope, Observation, now),
      conclusions: prune_schema(scope, Conclusion, now),
      peer_cards: prune_schema(scope, PeerCard, now),
      session_summaries: prune_schema(scope, SessionSummary, now),
      context_manifests: prune_schema(scope, ContextManifest, now),
      reasoning_attempts: prune_schema(scope, ReasoningAttempt, now)
    }
  end

  defp prune_schema(%Scope{} = scope, schema, now) do
    {count, _rows} =
      schema
      |> where([record], record.tenant_id == ^scope.tenant_id)
      |> where([record], not is_nil(record.expires_at))
      |> where([record], record.expires_at <= ^now)
      |> Repo.delete_all()

    count
  end

  defp scoped_session_attrs(schema, attrs, %Scope{} = scope, %MemorySession{} = memory_session) do
    schema
    |> scoped_attrs(attrs, scope)
    |> Map.merge(%{
      agent_memory_session_id: memory_session.id,
      chat_session_id: memory_session.chat_session_id
    })
    |> bind_raw_expiry(schema, scope)
  end

  # Accepted safe observations/conclusions/cards retain their own policy. Raw
  # message/event/summary copies always have a finite source-bound deadline.
  defp bind_raw_expiry(attrs, schema, scope)
       when schema in [Event, ReasoningAttempt, SessionSummary, ContextManifest] do
    message_ids =
      Enum.filter([attrs[:source_message_id] | attrs[:source_message_ids] || []], &is_integer/1)

    event_ids = attrs[:source_event_ids] || []
    attempt_ids = List.wrap(attrs[:reasoning_attempt_id])
    run_ids = List.wrap(attrs[:agent_run_id])

    source_expiries =
      Repo.all(
        from(m in AgenticAssistantPlatformVe.Chat.Message,
          where: m.tenant_id == ^scope.tenant_id and m.id in ^message_ids,
          select: m.retention_until
        ),
        log: false
      ) ++
        Repo.all(
          from(e in Event,
            where: e.tenant_id == ^scope.tenant_id and e.id in ^event_ids,
            select: e.expires_at
          ),
          log: false
        ) ++
        Repo.all(
          from(a in ReasoningAttempt,
            where: a.tenant_id == ^scope.tenant_id and a.id in ^attempt_ids,
            select: a.expires_at
          ),
          log: false
        ) ++
        Repo.all(
          from(r in AgenticAssistantPlatformVe.AgentRuntime.Run,
            where: r.tenant_id == ^scope.tenant_id and r.id in ^run_ids,
            select: r.content_expires_at
          ),
          log: false
        )

    expiry =
      Enum.reduce(
        [attrs[:expires_at] | source_expiries],
        DateTime.add(DateTime.utc_now(:second), 30, :day),
        fn value, acc ->
          case Ecto.Type.cast(:utc_datetime, value) do
            {:ok, %DateTime{} = expiry} ->
              AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.earliest(expiry, acc)

            _ ->
              acc
          end
        end
      )

    Map.put(attrs, :expires_at, DateTime.truncate(expiry, :second))
  end

  defp bind_raw_expiry(attrs, _schema, _scope), do: attrs

  defp put_conclusion_perspective(
         %{source_observation_id: source_observation_id} = attrs,
         %Scope{} = scope
       )
       when is_integer(source_observation_id) do
    if missing_perspective?(attrs) do
      case Repo.get_by(Observation, id: source_observation_id, tenant_id: scope.tenant_id) do
        %Observation{} = observation ->
          attrs
          |> put_if_nil(:observer_peer_id, observation.observer_peer_id)
          |> put_if_nil(:observed_peer_id, observation.observed_peer_id)

        nil ->
          attrs
      end
    else
      attrs
    end
  end

  defp put_conclusion_perspective(attrs, %Scope{}), do: attrs

  defp missing_perspective?(attrs) do
    is_nil(Map.get(attrs, :observer_peer_id)) or is_nil(Map.get(attrs, :observed_peer_id))
  end

  defp put_if_nil(attrs, _field, nil), do: attrs

  defp put_if_nil(attrs, field, value) do
    if is_nil(Map.get(attrs, field)), do: Map.put(attrs, field, value), else: attrs
  end

  defp scoped_attrs(schema, attrs, %Scope{} = scope) do
    schema
    |> normalize_attrs(attrs)
    |> Map.put(:tenant_id, scope.tenant_id)
  end

  defp normalize_attrs(schema, attrs) do
    fields = schema.__schema__(:fields)
    allowed_atoms = MapSet.new(fields)
    allowed_strings = Map.new(fields, fn field -> {Atom.to_string(field), field} end)

    attrs
    |> Map.new()
    |> Enum.reduce(%{}, fn
      {key, value}, acc when is_atom(key) ->
        if MapSet.member?(allowed_atoms, key), do: Map.put(acc, key, value), else: acc

      {key, value}, acc when is_binary(key) ->
        case Map.fetch(allowed_strings, key) do
          {:ok, field} -> Map.put(acc, field, value)
          :error -> acc
        end
    end)
  end

  defp ensure_chat_session(%Scope{} = scope, %ChatSession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_peer(%Scope{} = scope, %Peer{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_required_owned_id(scope, attrs, field, schema) do
    case fetch_attr(attrs, field, nil) do
      id when is_integer(id) -> ensure_owned_id(scope, id, schema)
      _other -> {:error, :not_found}
    end
  end

  defp ensure_optional_owned_id(scope, attrs, field, schema) do
    case fetch_attr(attrs, field, nil) do
      nil -> :ok
      id when is_integer(id) -> ensure_owned_id(scope, id, schema)
      _other -> {:error, :not_found}
    end
  end

  defp ensure_native_reasoning_binding(scope, memory_session, attrs) do
    case {fetch_attr(attrs, :agent_run_id, nil), fetch_attr(attrs, :agent_invocation_id, nil)} do
      {nil, nil} ->
        :ok

      {run_id, invocation} when is_binary(run_id) and is_binary(invocation) ->
        if Ecto.UUID.cast(invocation) != :error and
             Repo.exists?(
               from(c in AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.Cycle,
                 where:
                   c.run_id == ^run_id and c.tenant_id == ^scope.tenant_id and
                     c.agent_memory_session_id == ^memory_session.id
               ),
               log: false
             ), do: :ok, else: {:error, :not_found}

      _ ->
        {:error, :not_found}
    end
  end

  defp ensure_owned_id(%Scope{} = scope, id, schema) do
    if owned_id?(scope, id, schema), do: :ok, else: {:error, :not_found}
  end

  defp ensure_optional_owned_ids(scope, attrs, field, schema) do
    case fetch_attr(attrs, field, []) do
      ids when is_list(ids) ->
        if Enum.all?(ids, fn id -> is_integer(id) and owned_id?(scope, id, schema) end) do
          :ok
        else
          {:error, :not_found}
        end

      _other ->
        {:error, :not_found}
    end
  end

  defp owned_id?(%Scope{} = scope, id, schema) do
    query =
      schema
      |> where([record], record.id == ^id)
      |> where([record], record.tenant_id == ^scope.tenant_id)

    Repo.exists?(query)
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    where(query, [record], field(record, ^field) == ^value)
  end

  defp limit_option(opts) do
    case Keyword.get(opts, :limit, @default_limit) do
      value when is_integer(value) and value > 0 and value <= 200 -> value
      _other -> @default_limit
    end
  end

  defp safe_map(value) when is_map(value), do: value
  defp safe_map(_value), do: %{}

  defp fetch_attr(attrs, key, default) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end
end
