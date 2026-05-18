defmodule ChatbotHubVe.Chat.SessionMemory do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Tenants.Tenant

  @max_items 12
  @max_short_text 320
  @max_summary 900

  schema "chat_session_memories" do
    field :normalized_intent, :string
    field :active_intent, :string
    field :known_constraints, {:array, :map}, default: []
    field :prior_topics, {:array, :map}, default: []
    field :durable_facts, {:array, :map}, default: []
    field :products_discussed, {:array, :map}, default: []
    field :negative_catalog_findings, {:array, :map}, default: []
    field :unresolved_question, :string
    field :unresolved_questions, {:array, :map}, default: []
    field :clarification_count, :integer, default: 0
    field :last_recommendation_summary, :string
    field :last_calculated_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :session, Session, foreign_key: :chat_session_id

    timestamps(type: :utc_datetime)
  end

  def max_items, do: @max_items
  def max_short_text, do: @max_short_text
  def max_summary, do: @max_summary

  def create_changeset(memory, attrs) do
    memory
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :normalized_intent,
      :active_intent,
      :known_constraints,
      :prior_topics,
      :durable_facts,
      :products_discussed,
      :negative_catalog_findings,
      :unresolved_question,
      :unresolved_questions,
      :clarification_count,
      :last_recommendation_summary,
      :last_calculated_at,
      :metadata
    ])
    |> validate_required([:tenant_id, :chat_session_id])
    |> validate_common()
  end

  def update_changeset(memory, attrs) do
    memory
    |> cast(attrs, [
      :normalized_intent,
      :active_intent,
      :known_constraints,
      :prior_topics,
      :durable_facts,
      :products_discussed,
      :negative_catalog_findings,
      :unresolved_question,
      :unresolved_questions,
      :clarification_count,
      :last_recommendation_summary,
      :last_calculated_at,
      :metadata
    ])
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_length(:normalized_intent, max: @max_short_text)
    |> validate_length(:active_intent, max: @max_short_text)
    |> validate_length(:unresolved_question, max: @max_short_text)
    |> validate_length(:last_recommendation_summary, max: @max_summary)
    |> validate_number(:clarification_count, greater_than_or_equal_to: 0)
    |> validate_items(:known_constraints)
    |> validate_items(:prior_topics)
    |> validate_items(:durable_facts)
    |> validate_items(:products_discussed)
    |> validate_items(:negative_catalog_findings)
    |> validate_items(:unresolved_questions)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint([:tenant_id, :chat_session_id],
      name: :chat_session_memories_tenant_session_index
    )
    |> check_constraint(:clarification_count,
      name: :chat_session_memories_clarification_count_check
    )
  end

  defp validate_items(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      cond do
        not is_list(value) ->
          [{field, "must be a list"}]

        length(value) > @max_items ->
          [{field, "has too many items"}]

        not Enum.all?(value, &is_map/1) ->
          [{field, "must contain maps"}]

        true ->
          []
      end
    end)
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end
end
