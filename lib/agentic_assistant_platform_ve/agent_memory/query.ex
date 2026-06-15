defmodule AgenticAssistantPlatformVe.AgentMemory.Query do
  @moduledoc """
  Internal AgentMemory query surfaces for runtime prompts and admin debugging.

  These functions return safe memory products and source identifiers, not raw
  transcript rows or provider payloads.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.Search
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.Store
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @context_summary_limit 8
  @context_peer_card_limit 20
  @context_memory_limit 30
  @representation_limit 40

  def context(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session),
         {:ok, observed_peer} <- observed_peer(scope, memory_session, opts, required?: false),
         {:ok, search} <-
           Search.search(
             scope,
             memory_session,
             Keyword.get(opts, :query, ""),
             context_search_opts(observed_peer, opts)
           ) do
      summaries =
        scope
        |> Store.list_session_summaries(memory_session,
          status: "current",
          limit: Keyword.get(opts, :summary_limit, @context_summary_limit)
        )
        |> Enum.map(&summary_map/1)

      peer_cards =
        scope
        |> safe_peer_cards(
          observed_peer,
          Keyword.get(opts, :peer_card_limit, @context_peer_card_limit)
        )

      {:ok,
       %{
         prompt_ready: true,
         observed_peer: peer_map(observed_peer),
         summaries: summaries,
         peer_cards: peer_cards,
         memory: search.results,
         observations: Enum.filter(search.results, &(&1.type == :observation)),
         conclusions: Enum.filter(search.results, &(&1.type == :conclusion)),
         context_items: context_items(summaries, peer_cards, search.results),
         metadata:
           Map.merge(search.metadata, %{
             surface: :context,
             raw_transcript_included: false,
             provider_payload_included: false
           })
       }}
    end
  end

  def representation(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    with :ok <- ensure_memory_session(scope, memory_session),
         {:ok, observed_peer} <- observed_peer(scope, memory_session, opts, required?: true),
         {:ok, self_memory} <-
           perspective_memory(scope, memory_session, observed_peer, observed_peer, opts),
         {:ok, assistant_memory} <-
           assistant_observed_memory(scope, memory_session, observed_peer, opts) do
      peer_cards =
        scope
        |> safe_peer_cards(
          observed_peer,
          Keyword.get(opts, :peer_card_limit, @context_peer_card_limit)
        )

      {:ok,
       %{
         observed_peer: peer_map(observed_peer),
         self: %{
           observer_peer_id: observed_peer.id,
           observed_peer_id: observed_peer.id,
           memory: self_memory.results
         },
         assistant_observed: assistant_memory,
         peer_cards: peer_cards,
         metadata: %{
           surface: :representation,
           raw_transcript_included: false,
           provider_payload_included: false
         }
       }}
    end
  end

  def peer_cards(%Scope{} = scope, %Peer{} = observed_peer, opts \\ []) do
    with :ok <- ensure_peer(scope, observed_peer) do
      {:ok,
       %{
         observed_peer: peer_map(observed_peer),
         cards:
           scope
           |> Store.list_peer_cards(observed_peer,
             status: Keyword.get(opts, :status, "active"),
             entry_type: Keyword.get(opts, :entry_type),
             limit: Keyword.get(opts, :limit, @context_peer_card_limit)
           )
           |> Enum.map(&peer_card_map/1),
         metadata: %{
           surface: :peer_cards,
           raw_transcript_included: false,
           provider_payload_included: false
         }
       }}
    end
  end

  def conclusions(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    opts = Keyword.put(opts, :types, [:conclusion])

    with {:ok, search} <-
           Search.search(scope, memory_session, Keyword.get(opts, :query, ""), opts) do
      {:ok,
       %{
         conclusions: search.results,
         metadata:
           Map.merge(search.metadata, %{
             surface: :conclusions,
             raw_transcript_included: false,
             provider_payload_included: false
           })
       }}
    end
  end

  defp assistant_observed_memory(scope, memory_session, observed_peer, opts) do
    case Repo.get_by(Peer, tenant_id: scope.tenant_id, peer_key: Peer.assistant_key()) do
      %Peer{} = assistant_peer ->
        with {:ok, search} <-
               perspective_memory(scope, memory_session, assistant_peer, observed_peer, opts) do
          {:ok,
           %{
             observer_peer_id: assistant_peer.id,
             observed_peer_id: observed_peer.id,
             memory: search.results
           }}
        end

      nil ->
        {:ok,
         %{
           observer_peer_id: nil,
           observed_peer_id: observed_peer.id,
           memory: []
         }}
    end
  end

  defp perspective_memory(scope, memory_session, observer_peer, observed_peer, opts) do
    Search.search(scope, memory_session, Keyword.get(opts, :query, ""),
      observer_peer: observer_peer,
      observed_peer: observed_peer,
      limit: Keyword.get(opts, :limit, @representation_limit),
      types: Keyword.get(opts, :types, [:observation, :conclusion])
    )
  end

  defp context_search_opts(nil, opts) do
    opts
    |> search_filter_opts()
    |> Keyword.put_new(:limit, Keyword.get(opts, :memory_limit, @context_memory_limit))
  end

  defp context_search_opts(%Peer{} = observed_peer, opts) do
    context_search_opts(nil, opts)
    |> Keyword.put_new(:observed_peer, observed_peer)
  end

  defp search_filter_opts(opts) do
    Keyword.take(opts, [
      :conclusion_type,
      :fallback_scan_limit,
      :level,
      :limit,
      :memory_limit,
      :observation_level,
      :observed_peer,
      :observed_peer_id,
      :observer_peer,
      :observer_peer_id,
      :peer,
      :peer_id,
      :source_end_sequence,
      :source_range,
      :source_start_sequence,
      :status,
      :types
    ])
  end

  defp observed_peer(scope, memory_session, opts, required?: required?) do
    case explicit_observed_peer(opts) do
      nil ->
        case default_shopper_peer(scope, memory_session) do
          %Peer{} = peer -> {:ok, peer}
          nil when required? -> {:error, :not_found}
          nil -> {:ok, nil}
        end

      %Peer{} = peer ->
        with :ok <- ensure_peer(scope, peer), do: {:ok, peer}

      peer_id when is_integer(peer_id) ->
        case Repo.get_by(Peer, id: peer_id, tenant_id: scope.tenant_id) do
          %Peer{} = peer -> {:ok, peer}
          nil -> {:error, :not_found}
        end

      _other ->
        {:error, :not_found}
    end
  end

  defp explicit_observed_peer(opts) do
    opts[:observed_peer] || opts[:peer] || opts[:observed_peer_id] || opts[:peer_id]
  end

  defp default_shopper_peer(scope, memory_session) do
    Repo.get_by(Peer,
      tenant_id: scope.tenant_id,
      peer_key: Peer.shopper_key(memory_session.session_key)
    )
  end

  defp safe_peer_cards(_scope, nil, _limit), do: []

  defp safe_peer_cards(scope, observed_peer, limit) do
    scope
    |> Store.list_peer_cards(observed_peer, limit: limit)
    |> Enum.map(&peer_card_map/1)
  end

  defp context_items(summaries, peer_cards, memory_results) do
    summaries
    |> Enum.map(&Map.put(&1, :type, :summary))
    |> Kernel.++(Enum.map(peer_cards, &Map.put(&1, :type, :peer_card)))
    |> Kernel.++(memory_results)
  end

  defp summary_map(summary) do
    %{
      id: summary.id,
      summary_type: summary.summary_type,
      status: summary.status,
      content: summary.content_redacted,
      privacy_class: summary.privacy_class,
      source: %{
        start_sequence: summary.source_start_sequence,
        end_sequence: summary.source_end_sequence,
        message_ids: summary.source_message_ids,
        event_ids: summary.source_event_ids
      }
    }
  end

  defp peer_card_map(peer_card) do
    %{
      id: peer_card.id,
      entry_type: peer_card.entry_type,
      status: peer_card.status,
      content: peer_card.content,
      privacy_class: peer_card.privacy_class,
      perspective: %{
        observer_peer_id: peer_card.observer_peer_id,
        observed_peer_id: peer_card.observed_peer_id
      },
      source: %{
        start_sequence: peer_card.source_start_sequence,
        end_sequence: peer_card.source_end_sequence,
        message_ids: peer_card.source_message_ids,
        observation_ids: peer_card.source_observation_ids
      }
    }
  end

  defp peer_map(nil), do: nil

  defp peer_map(%Peer{} = peer) do
    %{
      id: peer.id,
      peer_key: peer.peer_key,
      peer_type: peer.peer_type,
      display_label: peer.display_label
    }
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_peer(%Scope{} = scope, %Peer{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end
end
