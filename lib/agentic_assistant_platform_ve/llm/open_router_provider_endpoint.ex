defmodule AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint do
  @moduledoc """
  Sanitized OpenRouter provider endpoint metadata for a global catalog model.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel

  schema "open_router_provider_endpoints" do
    field :provider_slug, :string
    field :provider_tag, :string
    field :provider_name, :string
    field :endpoint_id, :string
    field :status, :string
    field :supported_parameters, {:array, :string}, default: []
    field :prompt_micros_per_million, :integer
    field :completion_micros_per_million, :integer
    field :context_length, :integer
    field :max_completion_tokens, :integer
    field :latency_p50_ms, :integer
    field :latency_p90_ms, :integer
    field :throughput_p50_tokens_per_second, :decimal
    field :throughput_p90_tokens_per_second, :decimal
    field :uptime_percent, :decimal
    field :weighted_score, :decimal
    field :eligible, :boolean, default: false
    field :eligibility_reason, :string
    field :metadata_sha256, :string
    field :metadata_snapshot, :map, default: %{}

    belongs_to :open_router_model, OpenRouterModel

    timestamps(type: :utc_datetime)
  end

  def changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [
      :open_router_model_id,
      :provider_slug,
      :provider_tag,
      :provider_name,
      :endpoint_id,
      :status,
      :supported_parameters,
      :prompt_micros_per_million,
      :completion_micros_per_million,
      :context_length,
      :max_completion_tokens,
      :latency_p50_ms,
      :latency_p90_ms,
      :throughput_p50_tokens_per_second,
      :throughput_p90_tokens_per_second,
      :uptime_percent,
      :weighted_score,
      :eligible,
      :eligibility_reason,
      :metadata_sha256,
      :metadata_snapshot
    ])
    |> update_change(:provider_slug, &normalize_slug/1)
    |> validate_required([
      :open_router_model_id,
      :provider_slug,
      :supported_parameters,
      :eligible,
      :metadata_snapshot
    ])
    |> validate_length(:provider_slug, min: 1, max: 120)
    |> validate_length(:provider_tag, max: 120)
    |> validate_length(:provider_name, max: 180)
    |> validate_length(:endpoint_id, max: 180)
    |> validate_length(:status, max: 80)
    |> validate_length(:eligibility_reason, max: 220)
    |> validate_format(:metadata_sha256, ~r/\A[a-f0-9]{64}\z/)
    |> validate_supported_parameters()
    |> validate_number(:prompt_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:completion_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:context_length, greater_than: 0)
    |> validate_number(:max_completion_tokens, greater_than: 0)
    |> validate_number(:latency_p50_ms, greater_than_or_equal_to: 0)
    |> validate_number(:latency_p90_ms, greater_than_or_equal_to: 0)
    |> validate_number(:throughput_p50_tokens_per_second, greater_than_or_equal_to: 0)
    |> validate_number(:throughput_p90_tokens_per_second, greater_than_or_equal_to: 0)
    |> validate_number(:uptime_percent,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 100
    )
    |> validate_number(:weighted_score, greater_than_or_equal_to: 0)
    |> validate_map(:metadata_snapshot)
    |> foreign_key_constraint(:open_router_model_id)
    |> unique_constraint([:open_router_model_id, :provider_slug],
      name: :open_router_provider_endpoints_model_provider_index
    )
    |> check_constraint(:prompt_micros_per_million,
      name: :open_router_provider_endpoints_pricing_check
    )
    |> check_constraint(:latency_p50_ms, name: :open_router_provider_endpoints_metrics_check)
  end

  defp normalize_slug(slug) when is_binary(slug), do: slug |> String.trim() |> String.downcase()
  defp normalize_slug(slug), do: slug

  defp validate_supported_parameters(changeset) do
    validate_change(changeset, :supported_parameters, fn :supported_parameters, value ->
      cond do
        not is_list(value) ->
          [supported_parameters: "must be a list"]

        Enum.any?(value, &(not is_binary(&1))) ->
          [supported_parameters: "must contain only strings"]

        true ->
          []
      end
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
