defmodule AgenticAssistantPlatformVe.Chat.AttemptContextManifest do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  schema "llm_attempt_context_manifests" do
    field :workflow_phase, :string
    field :prompt_hash, :binary
    field :input_message_count, :integer
    field :input_token_estimate, :integer
    field :layers, {:array, :map}, default: []
    field :source_tokens, :map, default: %{}
    field :memory_snapshot, :map, default: %{}
    field :summary_snapshot, :map, default: %{}
    field :transcript_range, :map, default: %{}
    field :recall, :map, default: %{}
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :chat_session, Session
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def create_changeset(manifest, attrs) do
    manifest
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :prompt_hash,
      :input_message_count,
      :input_token_estimate,
      :layers,
      :source_tokens,
      :memory_snapshot,
      :summary_snapshot,
      :transcript_range,
      :recall,
      :metadata
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :prompt_hash,
      :input_message_count,
      :input_token_estimate
    ])
    |> validate_length(:workflow_phase, min: 1, max: 80)
    |> validate_number(:input_message_count, greater_than_or_equal_to: 0)
    |> validate_number(:input_token_estimate, greater_than_or_equal_to: 0)
    |> validate_map_list(:layers)
    |> validate_map(:source_tokens)
    |> validate_map(:memory_snapshot)
    |> validate_map(:summary_snapshot)
    |> validate_map(:transcript_range)
    |> validate_map(:recall)
    |> validate_map(:metadata)
    |> scrub_manifest_fields()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> unique_constraint(:llm_attempt_id,
      name: :llm_attempt_context_manifests_attempt_index
    )
    |> check_constraint(:input_message_count,
      name: :llm_attempt_context_manifests_input_message_count_nonnegative_check
    )
    |> check_constraint(:input_token_estimate,
      name: :llm_attempt_context_manifests_input_token_estimate_nonnegative_check
    )
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end

  defp validate_map_list(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      cond do
        not is_list(value) -> [{field, "must be a list"}]
        not Enum.all?(value, &is_map/1) -> [{field, "must contain maps"}]
        true -> []
      end
    end)
  end

  defp scrub_manifest_fields(changeset) do
    manifest =
      PromptManifest.scrub(%{
        "layers" => get_field(changeset, :layers, []),
        "source_tokens" => get_field(changeset, :source_tokens, %{}),
        "input_token_estimate" => get_field(changeset, :input_token_estimate, 0),
        "memory_snapshot" => get_field(changeset, :memory_snapshot, %{}),
        "summary_snapshot" => get_field(changeset, :summary_snapshot, %{}),
        "transcript_range" => get_field(changeset, :transcript_range, %{}),
        "recall" => get_field(changeset, :recall, %{}),
        "metadata" => get_field(changeset, :metadata, %{})
      })

    changeset
    |> put_change(:layers, manifest["layers"])
    |> put_change(:source_tokens, manifest["source_tokens"])
    |> put_change(:input_token_estimate, manifest["input_token_estimate"])
    |> put_change(:memory_snapshot, manifest["memory_snapshot"])
    |> put_change(:summary_snapshot, manifest["summary_snapshot"])
    |> put_change(:transcript_range, manifest["transcript_range"])
    |> put_change(:recall, manifest["recall"])
    |> put_change(:metadata, manifest["metadata"])
  end
end
