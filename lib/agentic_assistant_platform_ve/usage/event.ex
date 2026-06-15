defmodule AgenticAssistantPlatformVe.Usage.Event do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(succeeded failed rate_limited blocked skipped)
  @metadata_max_bytes 4_096
  @sensitive_keys ~w(
    prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password
    credential credentials authorization bearer cookie session
  )

  schema "usage_events" do
    field :event_type, :string
    field :source, :string
    field :status, :string, default: "succeeded"
    field :occurred_at, :utc_datetime
    field :idempotency_key, :string
    field :reference_type, :string
    field :reference_id, :integer
    field :reference_public_id, :string
    field :provider, :string, default: "none"
    field :model, :string, default: "none"
    field :error_type, :string
    field :message_count, :integer, default: 0
    field :llm_attempt_count, :integer, default: 0
    field :retrieval_count, :integer, default: 0
    field :integration_event_count, :integer, default: 0
    field :input_tokens, :integer, default: 0
    field :output_tokens, :integer, default: 0
    field :estimated_cost_micros, :integer, default: 0
    field :provider_actual_cost_micros, :integer, default: 0
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :tenant_id,
      :event_type,
      :source,
      :status,
      :occurred_at,
      :idempotency_key,
      :reference_type,
      :reference_id,
      :reference_public_id,
      :provider,
      :model,
      :error_type,
      :message_count,
      :llm_attempt_count,
      :retrieval_count,
      :integration_event_count,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :provider_actual_cost_micros,
      :metadata
    ])
    |> validate_required([:tenant_id, :event_type, :source, :status, :occurred_at])
    |> validate_length(:event_type, min: 1, max: 120)
    |> validate_length(:source, min: 1, max: 80)
    |> validate_length(:idempotency_key, max: 200)
    |> validate_length(:reference_type, max: 80)
    |> validate_length(:reference_public_id, max: 200)
    |> validate_length(:provider, max: 80)
    |> validate_length(:model, max: 160)
    |> validate_length(:error_type, max: 80)
    |> validate_inclusion(:status, @statuses)
    |> validate_nonnegative_counts()
    |> validate_metadata()
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:tenant_id, :idempotency_key],
      name: :usage_events_tenant_idempotency_key_index
    )
    |> check_constraint(:status, name: :usage_events_status_check)
    |> check_constraint(:message_count, name: :usage_events_counts_nonnegative_check)
    |> check_constraint(:provider_actual_cost_micros,
      name: :usage_events_provider_actual_cost_nonnegative_check
    )
  end

  def safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Enum.reject(fn {key, _value} -> sensitive_key?(key) end)
    |> Map.new()
  end

  def safe_metadata(_metadata), do: %{}

  defp validate_nonnegative_counts(changeset) do
    Enum.reduce(
      [
        :message_count,
        :llm_attempt_count,
        :retrieval_count,
        :integration_event_count,
        :input_tokens,
        :output_tokens,
        :estimated_cost_micros,
        :provider_actual_cost_micros
      ],
      changeset,
      &validate_number(&2, &1, greater_than_or_equal_to: 0)
    )
  end

  defp validate_metadata(changeset) do
    validate_change(changeset, :metadata, fn :metadata, metadata ->
      cond do
        not is_map(metadata) ->
          [metadata: "must be a map"]

        contains_sensitive_key?(metadata) ->
          [metadata: "must not contain raw credentials or private content"]

        metadata_size(metadata) > @metadata_max_bytes ->
          [metadata: "is too large"]

        true ->
          []
      end
    end)
  end

  defp contains_sensitive_key?(metadata) when is_map(metadata) do
    Enum.any?(metadata, fn {key, value} ->
      sensitive_key?(key) or (is_map(value) and contains_sensitive_key?(value))
    end)
  end

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()
    Enum.any?(@sensitive_keys, &String.contains?(normalized, &1))
  end

  defp metadata_size(metadata) do
    case Jason.encode(metadata) do
      {:ok, json} -> byte_size(json)
      {:error, _reason} -> @metadata_max_bytes + 1
    end
  end

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)
end
