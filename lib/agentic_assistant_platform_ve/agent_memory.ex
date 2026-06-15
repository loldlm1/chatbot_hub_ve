defmodule AgenticAssistantPlatformVe.AgentMemory do
  @moduledoc """
  Tenant-scoped storage boundary for app-owned agent memory products.

  This context stores only redacted events, derived observations, validated
  conclusions, peer cards, summaries, reasoning attempt metadata, and context
  manifests. Runtime chat wiring and LLM-backed derivation are introduced in
  later Phase 48 sprints.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Store

  defdelegate accept_derivation_attempt(scope, memory_session, derivation_attempt, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Acceptance

  defdelegate summarize_session(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Summarizer,
    as: :summarize

  defdelegate summarize_session_required(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Summarizer,
    as: :summarize_required

  defdelegate dream_consolidate(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Dreamer,
    as: :consolidate

  defdelegate search_memory(scope, memory_session, opts_or_query \\ "", opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Search,
    as: :search

  defdelegate query_context(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Query,
    as: :context

  defdelegate query_representation(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Query,
    as: :representation

  defdelegate query_peer_cards(scope, observed_peer, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Query,
    as: :peer_cards

  defdelegate query_conclusions(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.Query,
    as: :conclusions

  defdelegate list_reasoning_attempts(scope, memory_session, opts \\ []),
    to: AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts,
    as: :list_for_session

  defdelegate upsert_peer(scope, attrs), to: Store
  defdelegate upsert_session(scope, chat_session, attrs \\ %{}), to: Store
  defdelegate get_session(scope, id), to: Store
  defdelegate get_session_by_chat_session(scope, chat_session), to: Store
  defdelegate append_event(scope, memory_session, attrs), to: Store
  defdelegate create_reasoning_attempt(scope, memory_session, attrs), to: Store
  defdelegate create_observation(scope, memory_session, attrs), to: Store
  defdelegate create_conclusion(scope, memory_session, attrs), to: Store
  defdelegate create_peer_card(scope, attrs), to: Store
  defdelegate create_session_summary(scope, memory_session, attrs), to: Store
  defdelegate create_context_manifest(scope, memory_session, attrs), to: Store
  defdelegate list_events(scope, memory_session, opts \\ []), to: Store
  defdelegate list_observations(scope, memory_session, opts \\ []), to: Store
  defdelegate list_conclusions(scope, memory_session, opts \\ []), to: Store
  defdelegate list_session_summaries(scope, memory_session, opts \\ []), to: Store
  defdelegate list_peer_cards(scope, observed_peer, opts \\ []), to: Store
  defdelegate list_context_manifests(scope, memory_session, opts \\ []), to: Store
  defdelegate prune_expired(scope, now \\ DateTime.utc_now(:second)), to: Store
end
