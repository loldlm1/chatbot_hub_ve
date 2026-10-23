defmodule AgenticAssistantPlatformVe.RAG.RetrievalTrace do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @retrieval_modes ~w(none lexical vector hybrid)
  @live_facts_statuses ~w(skipped unavailable succeeded failed partial)
  @scope_types ~w(tenant organization)
  @public_id_prefix "rag_trace_"
  @public_id_bytes 12

  schema "rag_retrieval_traces" do
    field :agent_run_id, Ecto.UUID
    field :turn_generation, :integer
    field :public_id, :string
    field :scope_type, :string, default: "tenant"
    field :query_hash, :binary
    field :query_redacted, :string
    field :retrieval_mode, :string
    field :top_k, :integer
    field :result_count, :integer
    field :live_facts_status, :string, default: "skipped"
    field :items, {:array, :map}, default: []
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :chat_session, Session
    belongs_to :user_message, Message
    belongs_to :assistant_message, Message

    timestamps(type: :utc_datetime)
  end

  def create_changeset(trace, attrs) do
    trace
    |> cast(attrs, [
      :public_id,
      :agent_run_id,
      :turn_generation,
      :scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :chat_session_id,
      :user_message_id,
      :assistant_message_id,
      :query_hash,
      :query_redacted,
      :retrieval_mode,
      :top_k,
      :result_count,
      :live_facts_status,
      :items,
      :metadata
    ])
    |> put_generated_public_id()
    |> validate_required([
      :public_id,
      :scope_type,
      :chat_session_id,
      :query_hash,
      :retrieval_mode,
      :top_k,
      :result_count,
      :live_facts_status
    ])
    |> validate_common()
  end

  def update_changeset(trace, attrs) do
    trace
    |> cast(attrs, [:assistant_message_id, :metadata])
    |> validate_common()
  end

  def generate_public_id do
    random =
      @public_id_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    @public_id_prefix <> random
  end

  defp put_generated_public_id(changeset) do
    case get_field(changeset, :public_id) do
      value when is_binary(value) and value != "" -> changeset
      _value -> put_change(changeset, :public_id, generate_public_id())
    end
  end

  defp validate_common(changeset) do
    changeset
    |> validate_format(:public_id, ~r/^rag_trace_[A-Za-z0-9_-]+$/)
    |> validate_length(:query_redacted, max: 1_500)
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_inclusion(:retrieval_mode, @retrieval_modes)
    |> validate_inclusion(:live_facts_status, @live_facts_statuses)
    |> validate_number(:top_k, greater_than: 0)
    |> validate_number(:result_count, greater_than_or_equal_to: 0)
    |> validate_change(:items, fn :items, items ->
      if is_list(items) and Enum.all?(items, &is_map/1),
        do: [],
        else: [items: "must be a list of maps"]
    end)
    |> validate_change(:metadata, fn :metadata, metadata ->
      if is_map(metadata), do: [], else: [metadata: "must be a map"]
    end)
    |> validate_owner()
    |> foreign_key_constraint(:agent_run_id)
    |> check_constraint(:turn_generation, name: :native_retrieval_generation)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:assistant_message_id)
    |> unique_constraint(:public_id)
    |> check_constraint(:public_id, name: :rag_retrieval_traces_public_id_format_check)
    |> check_constraint(:scope_type, name: :rag_retrieval_traces_scope_type_check)
    |> check_constraint(:tenant_id, name: :rag_retrieval_traces_owner_check)
    |> check_constraint(:retrieval_mode, name: :rag_retrieval_traces_retrieval_mode_check)
    |> check_constraint(:live_facts_status,
      name: :rag_retrieval_traces_live_facts_status_check
    )
    |> check_constraint(:top_k, name: :rag_retrieval_traces_top_k_positive_check)
    |> check_constraint(:result_count,
      name: :rag_retrieval_traces_result_count_nonnegative_check
    )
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
