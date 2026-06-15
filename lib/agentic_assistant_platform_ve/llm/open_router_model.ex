defmodule AgenticAssistantPlatformVe.LLM.OpenRouterModel do
  @moduledoc """
  Global OpenRouter model catalog entry.

  This catalog is platform-level configuration, not tenant data. Tenant routing
  must derive selectable route ids from validated and enabled records only.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.LLM.OpenRouterModelValidationRun
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint

  @statuses ~w(pending_validation validating validated validation_failed discarded disabled)
  @route_prefix "openrouter/"

  schema "open_router_models" do
    field :model_id, :string
    field :label, :string
    field :status, :string, default: "pending_validation"
    field :enabled, :boolean, default: true
    field :catalog_position, :integer
    field :validation_attempt_count, :integer, default: 0
    field :prompt_micros_per_million, :integer
    field :completion_micros_per_million, :integer
    field :currency, :string, default: "USD"
    field :context_length, :integer
    field :max_completion_tokens, :integer
    field :capabilities, :map, default: %{}
    field :metadata, :map, default: %{}
    field :last_synced_at, :utc_datetime
    field :validated_at, :utc_datetime
    field :disabled_at, :utc_datetime

    has_many :provider_endpoints, OpenRouterProviderEndpoint, foreign_key: :open_router_model_id

    has_many :validation_runs, OpenRouterModelValidationRun, foreign_key: :open_router_model_id

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def route_id(%__MODULE__{model_id: model_id}), do: route_id(model_id)
  def route_id(model_id) when is_binary(model_id), do: @route_prefix <> model_id
  def route_id(_model_id), do: nil

  def normalize_model_id(model_id) when is_binary(model_id), do: String.trim(model_id)
  def normalize_model_id(_model_id), do: ""

  def changeset(model, attrs) do
    model
    |> cast(attrs, [
      :model_id,
      :label,
      :status,
      :enabled,
      :catalog_position,
      :validation_attempt_count,
      :prompt_micros_per_million,
      :completion_micros_per_million,
      :currency,
      :context_length,
      :max_completion_tokens,
      :capabilities,
      :metadata,
      :last_synced_at,
      :validated_at,
      :disabled_at
    ])
    |> update_change(:model_id, &normalize_model_id/1)
    |> validate_required([
      :model_id,
      :status,
      :enabled,
      :catalog_position,
      :validation_attempt_count,
      :currency,
      :capabilities,
      :metadata
    ])
    |> validate_model_id()
    |> validate_length(:model_id, max: 180)
    |> validate_length(:label, max: 180)
    |> validate_length(:currency, is: 3)
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:catalog_position, greater_than: 0)
    |> validate_number(:validation_attempt_count, greater_than_or_equal_to: 0)
    |> validate_number(:prompt_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:completion_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:context_length, greater_than: 0)
    |> validate_number(:max_completion_tokens, greater_than: 0)
    |> validate_map(:capabilities)
    |> validate_map(:metadata)
    |> unique_constraint(:model_id, name: :open_router_models_model_id_index)
    |> check_constraint(:status, name: :open_router_models_status_check)
    |> check_constraint(:catalog_position, name: :open_router_models_catalog_position_check)
    |> check_constraint(:validation_attempt_count, name: :open_router_models_attempt_count_check)
    |> check_constraint(:prompt_micros_per_million, name: :open_router_models_pricing_check)
  end

  defp validate_model_id(changeset) do
    changeset
    |> validate_change(:model_id, fn :model_id, model_id ->
      cond do
        String.starts_with?(model_id, @route_prefix) ->
          [model_id: "must be an OpenRouter model id without the openrouter/ route prefix"]

        not String.contains?(model_id, "/") ->
          [model_id: "must include provider and model slug"]

        String.match?(model_id, ~r/\s/) ->
          [model_id: "must not contain whitespace"]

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
