defmodule AgenticAssistantPlatformVe.LLM.Attempt do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(started succeeded failed retrying)
  @scope_types ~w(tenant organization)

  schema "llm_attempts" do
    field :scope_type, :string, default: "tenant"
    field :provider, :string
    field :model, :string
    field :status, :string
    field :attempt_number, :integer
    field :input_hash, :binary
    field :input_message_count, :integer
    field :latency_ms, :integer
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :estimated_cost_micros, :integer
    field :provider_actual_cost_micros, :integer
    field :error_type, :string
    field :error_message, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :chat_session, Session
    belongs_to :user_message, Message
    belongs_to :assistant_message, Message

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def create_changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :chat_session_id,
      :user_message_id,
      :assistant_message_id,
      :provider,
      :model,
      :status,
      :attempt_number,
      :input_hash,
      :input_message_count,
      :latency_ms,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :provider_actual_cost_micros,
      :error_type,
      :error_message,
      :metadata
    ])
    |> validate_required([
      :scope_type,
      :chat_session_id,
      :provider,
      :model,
      :status,
      :attempt_number,
      :input_hash,
      :input_message_count
    ])
    |> validate_common()
  end

  def update_changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :assistant_message_id,
      :model,
      :status,
      :latency_ms,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :provider_actual_cost_micros,
      :error_type,
      :error_message,
      :metadata
    ])
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_length(:provider, min: 1, max: 80)
    |> validate_length(:model, min: 1, max: 160)
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:attempt_number, greater_than: 0)
    |> validate_number(:input_message_count, greater_than_or_equal_to: 0)
    |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
    |> validate_number(:input_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:output_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:estimated_cost_micros, greater_than_or_equal_to: 0)
    |> validate_number(:provider_actual_cost_micros, greater_than_or_equal_to: 0)
    |> validate_length(:error_type, max: 80)
    |> validate_length(:error_message, max: 500)
    |> validate_metadata_map()
    |> validate_owner()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:assistant_message_id)
    |> check_constraint(:status, name: :llm_attempts_status_check)
    |> check_constraint(:scope_type, name: :llm_attempts_scope_type_check)
    |> check_constraint(:tenant_id, name: :llm_attempts_owner_check)
    |> check_constraint(:attempt_number, name: :llm_attempts_attempt_number_positive_check)
    |> check_constraint(:input_message_count,
      name: :llm_attempts_input_message_count_nonnegative_check
    )
    |> check_constraint(:provider_actual_cost_micros,
      name: :llm_attempts_provider_actual_cost_nonnegative_check
    )
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end

  defp validate_owner(changeset) do
    case get_field(changeset, :scope_type) do
      "tenant" ->
        changeset
        |> validate_required([:tenant_id])
        |> validate_absent(:organization_id)

      "organization" ->
        changeset
        |> validate_required([:organization_id, :assistant_id])
        |> validate_absent(:tenant_id)

      _other ->
        changeset
    end
  end

  defp validate_absent(changeset, field) do
    case get_field(changeset, field) do
      nil -> changeset
      _value -> add_error(changeset, field, "must be blank for this scope")
    end
  end
end
