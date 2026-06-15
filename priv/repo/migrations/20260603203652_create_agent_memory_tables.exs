defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgentMemoryTables do
  use Ecto.Migration

  def change do
    create table(:agent_memory_peers) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :peer_key, :string, null: false
      add :peer_type, :string, null: false
      add :display_label, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agent_memory_peers, [:tenant_id, :peer_key],
             name: :agent_memory_peers_tenant_peer_key_index
           )

    create index(:agent_memory_peers, [:tenant_id, :peer_type],
             name: :agent_memory_peers_tenant_peer_type_index
           )

    create constraint(:agent_memory_peers, :agent_memory_peers_peer_type_check,
             check: "peer_type IN ('shopper', 'assistant', 'operator', 'store', 'system')"
           )

    create table(:agent_memory_sessions) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :session_key, :string, null: false
      add :status, :string, null: false, default: "active"
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agent_memory_sessions, [:tenant_id, :chat_session_id],
             name: :agent_memory_sessions_tenant_chat_session_index
           )

    create unique_index(:agent_memory_sessions, [:tenant_id, :session_key],
             name: :agent_memory_sessions_tenant_session_key_index
           )

    create index(:agent_memory_sessions, [:tenant_id, :status],
             name: :agent_memory_sessions_tenant_status_index
           )

    create constraint(:agent_memory_sessions, :agent_memory_sessions_status_check,
             check: "status IN ('active', 'closed', 'expired')"
           )

    create table(:agent_memory_reasoning_attempts) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :llm_attempt_id, references(:llm_attempts, on_delete: :nilify_all)
      add :attempt_type, :string, null: false
      add :status, :string, null: false, default: "started"
      add :provider, :string
      add :model, :string
      add :schema_name, :string, null: false
      add :schema_version, :integer, null: false
      add :schema_hash, :binary
      add :input_hash, :binary
      add :output_hash, :binary
      add :sanitized_output, :map, null: false, default: fragment("'{}'::jsonb")
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :source_event_ids, {:array, :integer}, null: false, default: []
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :latency_ms, :integer
      add :error_type, :string
      add :error_message, :string
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime, null: false
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:agent_memory_reasoning_attempts, [:tenant_id, :chat_session_id],
             name: :agent_memory_reasoning_attempts_tenant_session_index
           )

    create index(:agent_memory_reasoning_attempts, [:tenant_id, :attempt_type, :status],
             name: :agent_memory_reasoning_attempts_tenant_type_status_index
           )

    create index(:agent_memory_reasoning_attempts, [:expires_at],
             name: :agent_memory_reasoning_attempts_expires_at_index
           )

    create constraint(:agent_memory_reasoning_attempts, :am_reasoning_attempts_type_check,
             check:
               "attempt_type IN ('memory_derivation', 'memory_validation', 'summary', 'context_assembly', 'consolidation')"
           )

    create constraint(:agent_memory_reasoning_attempts, :am_reasoning_attempts_status_check,
             check: "status IN ('started', 'succeeded', 'failed', 'skipped')"
           )

    create constraint(:agent_memory_reasoning_attempts, :am_reasoning_schema_version_check,
             check: "schema_version > 0"
           )

    create constraint(:agent_memory_reasoning_attempts, :am_reasoning_source_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_events) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :agent_memory_peer_id, references(:agent_memory_peers, on_delete: :nilify_all)
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :chat_turn_id, references(:chat_turns, on_delete: :nilify_all)
      add :source_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :event_key, :string, null: false
      add :event_type, :string, null: false
      add :role, :string, null: false
      add :content_redacted, :text
      add :content_hash, :binary
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :payload, :map, null: false, default: fragment("'{}'::jsonb")
      add :privacy_class, :string, null: false
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime, null: false
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agent_memory_events, [:tenant_id, :event_key],
             name: :agent_memory_events_tenant_event_key_index
           )

    create index(:agent_memory_events, [:tenant_id, :chat_session_id, :inserted_at],
             name: :agent_memory_events_tenant_session_inserted_at_index
           )

    create index(:agent_memory_events, [:tenant_id, :chat_turn_id],
             name: :agent_memory_events_tenant_turn_index
           )

    create index(:agent_memory_events, [:expires_at], name: :agent_memory_events_expires_at_index)

    create constraint(:agent_memory_events, :agent_memory_events_type_check,
             check:
               "event_type IN ('user_message', 'assistant_message', 'tool_result', 'negative_finding', 'system_event', 'summary_input')"
           )

    create constraint(:agent_memory_events, :agent_memory_events_role_check,
             check: "role IN ('user', 'assistant', 'system', 'tool')"
           )

    create constraint(:agent_memory_events, :agent_memory_events_privacy_class_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )

    create constraint(:agent_memory_events, :agent_memory_events_source_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_observations) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :observer_peer_id, references(:agent_memory_peers, on_delete: :nilify_all)
      add :observed_peer_id, references(:agent_memory_peers, on_delete: :nilify_all)
      add :source_event_id, references(:agent_memory_events, on_delete: :nilify_all)
      add :level, :string, null: false
      add :status, :string, null: false, default: "candidate"
      add :content, :text, null: false
      add :content_hash, :binary, null: false
      add :confidence, :string, null: false, default: "medium"
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :source_event_ids, {:array, :integer}, null: false, default: []
      add :privacy_class, :string, null: false, default: "derived"
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :agent_memory_observations,
             [
               :tenant_id,
               :chat_session_id,
               :level,
               :content_hash,
               :source_start_sequence,
               :source_end_sequence
             ],
             name: :agent_memory_observations_source_dedupe_index
           )

    create index(:agent_memory_observations, [:tenant_id, :chat_session_id, :status],
             name: :agent_memory_observations_tenant_session_status_index
           )

    create index(:agent_memory_observations, [:tenant_id, :observed_peer_id, :level],
             name: :agent_memory_observations_tenant_peer_level_index
           )

    create index(:agent_memory_observations, [:expires_at],
             name: :agent_memory_observations_expires_at_index
           )

    create constraint(:agent_memory_observations, :agent_memory_observations_level_check,
             check:
               "level IN ('explicit', 'deductive', 'inductive', 'contradiction', 'commitment', 'negative_finding')"
           )

    create constraint(:agent_memory_observations, :agent_memory_observations_status_check,
             check: "status IN ('candidate', 'accepted', 'rejected', 'superseded')"
           )

    create constraint(:agent_memory_observations, :agent_memory_observations_confidence_check,
             check: "confidence IN ('low', 'medium', 'high', 'certain')"
           )

    create constraint(:agent_memory_observations, :am_observations_privacy_class_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )

    create constraint(:agent_memory_observations, :am_observations_source_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_conclusions) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false

      add :reasoning_attempt_id,
          references(:agent_memory_reasoning_attempts, on_delete: :nilify_all)

      add :source_observation_id, references(:agent_memory_observations, on_delete: :nilify_all)
      add :conclusion_type, :string, null: false
      add :status, :string, null: false, default: "candidate"
      add :content, :text, null: false
      add :content_hash, :binary, null: false
      add :confidence, :string, null: false, default: "medium"
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :source_event_ids, {:array, :integer}, null: false, default: []
      add :source_observation_ids, {:array, :integer}, null: false, default: []
      add :privacy_class, :string, null: false, default: "derived"
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :agent_memory_conclusions,
             [
               :tenant_id,
               :chat_session_id,
               :conclusion_type,
               :content_hash,
               :source_start_sequence,
               :source_end_sequence
             ],
             name: :agent_memory_conclusions_source_dedupe_index
           )

    create index(:agent_memory_conclusions, [:tenant_id, :chat_session_id, :status],
             name: :agent_memory_conclusions_tenant_session_status_index
           )

    create index(:agent_memory_conclusions, [:tenant_id, :conclusion_type, :status],
             name: :agent_memory_conclusions_tenant_type_status_index
           )

    create index(:agent_memory_conclusions, [:expires_at],
             name: :agent_memory_conclusions_expires_at_index
           )

    create constraint(:agent_memory_conclusions, :agent_memory_conclusions_type_check,
             check:
               "conclusion_type IN ('deductive', 'inductive', 'abductive', 'contradiction', 'current_state')"
           )

    create constraint(:agent_memory_conclusions, :agent_memory_conclusions_status_check,
             check: "status IN ('candidate', 'accepted', 'rejected', 'superseded')"
           )

    create constraint(:agent_memory_conclusions, :agent_memory_conclusions_confidence_check,
             check: "confidence IN ('low', 'medium', 'high', 'certain')"
           )

    create constraint(:agent_memory_conclusions, :am_conclusions_privacy_class_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )

    create constraint(:agent_memory_conclusions, :am_conclusions_source_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_peer_cards) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :observer_peer_id, references(:agent_memory_peers, on_delete: :delete_all), null: false

      add :observed_peer_id, references(:agent_memory_peers, on_delete: :delete_all), null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :nilify_all)
      add :source_observation_id, references(:agent_memory_observations, on_delete: :nilify_all)
      add :entry_type, :string, null: false
      add :status, :string, null: false, default: "active"
      add :content, :text, null: false
      add :content_hash, :binary, null: false
      add :position, :integer, null: false, default: 1
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :source_observation_ids, {:array, :integer}, null: false, default: []
      add :privacy_class, :string, null: false, default: "derived"
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :agent_memory_peer_cards,
             [:tenant_id, :observer_peer_id, :observed_peer_id, :entry_type, :content_hash],
             name: :agent_memory_peer_cards_tenant_peer_entry_index
           )

    create index(:agent_memory_peer_cards, [:tenant_id, :observed_peer_id, :status],
             name: :agent_memory_peer_cards_tenant_observed_status_index
           )

    create index(:agent_memory_peer_cards, [:tenant_id, :chat_session_id],
             name: :agent_memory_peer_cards_tenant_session_index
           )

    create index(:agent_memory_peer_cards, [:expires_at],
             name: :agent_memory_peer_cards_expires_at_index
           )

    create constraint(:agent_memory_peer_cards, :agent_memory_peer_cards_entry_type_check,
             check: "entry_type IN ('identity', 'preference', 'trait', 'instruction')"
           )

    create constraint(:agent_memory_peer_cards, :agent_memory_peer_cards_status_check,
             check: "status IN ('active', 'superseded', 'rejected')"
           )

    create constraint(:agent_memory_peer_cards, :agent_memory_peer_cards_position_check,
             check: "position > 0 AND position <= 40"
           )

    create constraint(:agent_memory_peer_cards, :am_peer_cards_privacy_class_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )

    create constraint(:agent_memory_peer_cards, :am_peer_cards_source_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_session_summaries) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false

      add :reasoning_attempt_id,
          references(:agent_memory_reasoning_attempts, on_delete: :nilify_all)

      add :summary_type, :string, null: false
      add :status, :string, null: false, default: "current"
      add :content_redacted, :text, null: false
      add :content_hash, :binary, null: false
      add :summary_token_estimate, :integer, null: false, default: 0
      add :source_start_sequence, :integer
      add :source_end_sequence, :integer
      add :source_message_ids, {:array, :integer}, null: false, default: []
      add :source_event_ids, {:array, :integer}, null: false, default: []
      add :privacy_class, :string, null: false, default: "derived"
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :agent_memory_session_summaries,
             [:tenant_id, :chat_session_id, :summary_type, :source_end_sequence],
             name: :agent_memory_session_summaries_source_index
           )

    create index(:agent_memory_session_summaries, [:tenant_id, :chat_session_id, :status],
             name: :agent_memory_session_summaries_status_index
           )

    create index(:agent_memory_session_summaries, [:expires_at],
             name: :agent_memory_session_summaries_expires_at_index
           )

    create constraint(:agent_memory_session_summaries, :am_session_summaries_type_check,
             check: "summary_type IN ('short', 'long', 'current_state')"
           )

    create constraint(:agent_memory_session_summaries, :am_session_summaries_status_check,
             check: "status IN ('current', 'superseded', 'failed')"
           )

    create constraint(:agent_memory_session_summaries, :am_session_summaries_tokens_check,
             check: "summary_token_estimate >= 0"
           )

    create constraint(:agent_memory_session_summaries, :am_session_summaries_privacy_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )

    create constraint(:agent_memory_session_summaries, :am_session_summaries_range_check,
             check:
               "(source_start_sequence IS NULL AND source_end_sequence IS NULL) OR (source_start_sequence > 0 AND source_end_sequence >= source_start_sequence)"
           )

    create table(:agent_memory_context_manifests) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false

      add :agent_memory_session_id, references(:agent_memory_sessions, on_delete: :delete_all),
        null: false

      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :llm_attempt_id, references(:llm_attempts, on_delete: :nilify_all)

      add :reasoning_attempt_id,
          references(:agent_memory_reasoning_attempts, on_delete: :nilify_all)

      add :manifest_type, :string, null: false
      add :context_hash, :binary, null: false
      add :input_token_estimate, :integer, null: false, default: 0
      add :layers, {:array, :map}, null: false, default: []
      add :source_token_counts, :map, null: false, default: fragment("'{}'::jsonb")
      add :omissions, :map, null: false, default: fragment("'{}'::jsonb")
      add :privacy_class, :string, null: false, default: "derived"
      add :retention_policy, :string, null: false
      add :expires_at, :utc_datetime, null: false
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create index(:agent_memory_context_manifests, [:tenant_id, :chat_session_id, :inserted_at],
             name: :agent_memory_context_manifests_tenant_session_index
           )

    create index(:agent_memory_context_manifests, [:tenant_id, :manifest_type],
             name: :agent_memory_context_manifests_tenant_type_index
           )

    create index(:agent_memory_context_manifests, [:expires_at],
             name: :agent_memory_context_manifests_expires_at_index
           )

    create constraint(:agent_memory_context_manifests, :am_context_manifests_type_check,
             check:
               "manifest_type IN ('planner', 'tool_orchestrator', 'final_answer', 'memory_derivation', 'summary')"
           )

    create constraint(:agent_memory_context_manifests, :am_context_manifests_tokens_check,
             check: "input_token_estimate >= 0"
           )

    create constraint(:agent_memory_context_manifests, :am_context_manifests_privacy_check,
             check: "privacy_class IN ('redacted_message', 'safe_metadata', 'derived')"
           )
  end
end
