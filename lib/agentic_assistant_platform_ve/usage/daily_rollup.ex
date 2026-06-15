defmodule AgenticAssistantPlatformVe.Usage.DailyRollup do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  schema "usage_daily_rollups" do
    field :date, :date
    field :event_type, :string, default: "all"
    field :source, :string, default: "all"
    field :status, :string, default: "all"
    field :provider, :string, default: "all"
    field :model, :string, default: "all"
    field :event_count, :integer, default: 0
    field :message_count, :integer, default: 0
    field :llm_attempt_count, :integer, default: 0
    field :retrieval_count, :integer, default: 0
    field :integration_event_count, :integer, default: 0
    field :input_tokens, :integer, default: 0
    field :output_tokens, :integer, default: 0
    field :estimated_cost_micros, :integer, default: 0
    field :provider_actual_cost_micros, :integer, default: 0
    field :error_count, :integer, default: 0
    field :rate_limited_count, :integer, default: 0
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def changeset(rollup, attrs) do
    rollup
    |> cast(attrs, [
      :tenant_id,
      :date,
      :event_type,
      :source,
      :status,
      :provider,
      :model,
      :event_count,
      :message_count,
      :llm_attempt_count,
      :retrieval_count,
      :integration_event_count,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :provider_actual_cost_micros,
      :error_count,
      :rate_limited_count,
      :metadata
    ])
    |> validate_required([:tenant_id, :date, :event_type, :source, :status, :provider, :model])
    |> validate_length(:event_type, min: 1, max: 120)
    |> validate_length(:source, min: 1, max: 80)
    |> validate_length(:status, min: 1, max: 80)
    |> validate_length(:provider, min: 1, max: 80)
    |> validate_length(:model, min: 1, max: 160)
    |> validate_nonnegative_counts()
    |> validate_change(:metadata, fn :metadata, metadata ->
      if is_map(metadata), do: [], else: [metadata: "must be a map"]
    end)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(
      [:tenant_id, :date, :event_type, :source, :status, :provider, :model],
      name: :usage_daily_rollups_unique_dimension_index
    )
    |> check_constraint(:event_count, name: :usage_daily_rollups_counts_nonnegative_check)
    |> check_constraint(:provider_actual_cost_micros,
      name: :usage_daily_rollups_provider_actual_cost_nonnegative_check
    )
  end

  defp validate_nonnegative_counts(changeset) do
    Enum.reduce(
      [
        :event_count,
        :message_count,
        :llm_attempt_count,
        :retrieval_count,
        :integration_event_count,
        :input_tokens,
        :output_tokens,
        :estimated_cost_micros,
        :provider_actual_cost_micros,
        :error_count,
        :rate_limited_count
      ],
      changeset,
      &validate_number(&2, &1, greater_than_or_equal_to: 0)
    )
  end
end
