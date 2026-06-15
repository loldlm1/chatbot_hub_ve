defmodule AgenticAssistantPlatformVe.AgentMemory.ContextManifest do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Session, as: ChatSession
  alias AgenticAssistantPlatformVe.LLM.Attempt, as: LLMAttempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @manifest_types ~w(planner tool_orchestrator final_answer memory_derivation summary)
  @privacy_classes ~w(redacted_message safe_metadata derived)

  schema "agent_memory_context_manifests" do
    field :manifest_type, :string
    field :context_hash, :binary
    field :input_token_estimate, :integer, default: 0
    field :layers, {:array, :map}, default: []
    field :source_token_counts, :map, default: %{}
    field :omissions, :map, default: %{}
    field :privacy_class, :string, default: "derived"
    field :retention_policy, :string
    field :expires_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :memory_session, MemorySession, foreign_key: :agent_memory_session_id
    belongs_to :chat_session, ChatSession
    belongs_to :llm_attempt, LLMAttempt
    belongs_to :reasoning_attempt, ReasoningAttempt

    timestamps(type: :utc_datetime)
  end

  def manifest_types, do: @manifest_types

  def changeset(manifest, attrs) do
    manifest
    |> cast(attrs, [
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :llm_attempt_id,
      :reasoning_attempt_id,
      :manifest_type,
      :context_hash,
      :input_token_estimate,
      :layers,
      :source_token_counts,
      :omissions,
      :privacy_class,
      :retention_policy,
      :expires_at,
      :metadata
    ])
    |> validate_required([
      :tenant_id,
      :agent_memory_session_id,
      :chat_session_id,
      :manifest_type,
      :context_hash,
      :input_token_estimate,
      :privacy_class,
      :expires_at
    ])
    |> ChangesetHelpers.validate_retention_policy()
    |> validate_inclusion(:manifest_type, @manifest_types)
    |> validate_inclusion(:privacy_class, @privacy_classes)
    |> validate_number(:input_token_estimate, greater_than_or_equal_to: 0)
    |> ChangesetHelpers.validate_binary_hash(:context_hash)
    |> ChangesetHelpers.validate_map_list(:layers)
    |> ChangesetHelpers.validate_metadata_map([:source_token_counts, :omissions, :metadata])
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:agent_memory_session_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> foreign_key_constraint(:reasoning_attempt_id)
    |> check_constraint(:manifest_type, name: :am_context_manifests_type_check)
    |> check_constraint(:input_token_estimate, name: :am_context_manifests_tokens_check)
    |> check_constraint(:privacy_class, name: :am_context_manifests_privacy_check)
  end
end
