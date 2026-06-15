defmodule AgenticAssistantPlatformVe.LLM.ProviderPathEvent do
  @moduledoc """
  Short-lived, tenant-scoped provider path outcome for route quality auditing.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @attempt_statuses ~w(succeeded failed retrying)
  @path_statuses ~w(succeeded failed unknown)

  schema "llm_provider_path_events" do
    field :source_index, :integer, default: 0
    field :workflow_phase, :string
    field :provider, :string
    field :requested_model, :string
    field :response_model, :string
    field :route_id, :string
    field :route_candidate_id, :string
    field :route_candidate_role, :string
    field :provider_strategy, :string

    field :openrouter_provider_name, :string
    field :openrouter_endpoint_id, :string
    field :openrouter_model_permaslug, :string
    field :openrouter_status, :integer

    field :attempt_status, :string
    field :path_status, :string
    field :failure_category, :string
    field :error_type, :string
    field :contract_failure, :string

    field :latency_ms, :integer
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :estimated_cost_micros, :integer
    field :request_flags, :map, default: %{}
    field :metadata, :map, default: %{}
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :chat_session, Session
    belongs_to :user_message, Message
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  def create_changeset(event, attrs) do
    event
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :user_message_id,
      :llm_attempt_id,
      :source_index,
      :workflow_phase,
      :provider,
      :requested_model,
      :response_model,
      :route_id,
      :route_candidate_id,
      :route_candidate_role,
      :provider_strategy,
      :openrouter_provider_name,
      :openrouter_endpoint_id,
      :openrouter_model_permaslug,
      :openrouter_status,
      :attempt_status,
      :path_status,
      :failure_category,
      :error_type,
      :contract_failure,
      :latency_ms,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :request_flags,
      :metadata,
      :expires_at
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :source_index,
      :workflow_phase,
      :provider,
      :requested_model,
      :attempt_status,
      :path_status,
      :request_flags,
      :metadata,
      :expires_at
    ])
    |> validate_inclusion(:attempt_status, @attempt_statuses)
    |> validate_inclusion(:path_status, @path_statuses)
    |> validate_number(:source_index, greater_than_or_equal_to: 0)
    |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
    |> validate_number(:input_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:output_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:estimated_cost_micros, greater_than_or_equal_to: 0)
    |> validate_length(:workflow_phase, max: 80)
    |> validate_length(:provider, max: 80)
    |> validate_length(:requested_model, max: 160)
    |> validate_length(:response_model, max: 160)
    |> validate_length(:route_id, max: 220)
    |> validate_length(:route_candidate_id, max: 220)
    |> validate_length(:route_candidate_role, max: 80)
    |> validate_length(:provider_strategy, max: 120)
    |> validate_length(:openrouter_provider_name, max: 160)
    |> validate_length(:openrouter_endpoint_id, max: 160)
    |> validate_length(:openrouter_model_permaslug, max: 220)
    |> validate_length(:failure_category, max: 120)
    |> validate_length(:error_type, max: 80)
    |> validate_length(:contract_failure, max: 160)
    |> validate_map(:request_flags)
    |> validate_map(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> unique_constraint([:llm_attempt_id, :source_index],
      name: :llm_provider_path_events_attempt_source_index
    )
    |> check_constraint(:source_index, name: :llm_provider_path_events_source_index_check)
    |> check_constraint(:attempt_status, name: :llm_provider_path_events_attempt_status_check)
    |> check_constraint(:path_status, name: :llm_provider_path_events_path_status_check)
    |> check_constraint(:latency_ms, name: :llm_provider_path_events_tokens_nonnegative_check)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
