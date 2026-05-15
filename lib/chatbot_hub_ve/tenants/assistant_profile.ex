defmodule ChatbotHubVe.Tenants.AssistantProfile do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Tenants.Tenant

  @array_fields ~w(
    target_customers
    customer_intents
    preferred_terms
    selection_heuristics
    clarification_questions
    claims_to_avoid
  )a

  schema "tenant_assistant_profiles" do
    field :enabled, :boolean, default: false
    field :niche, :string
    field :target_customers, {:array, :string}, default: []
    field :customer_intents, {:array, :string}, default: []
    field :preferred_terms, {:array, :string}, default: []
    field :selection_heuristics, {:array, :string}, default: []
    field :clarification_questions, {:array, :string}, default: []
    field :claims_to_avoid, {:array, :string}, default: []
    field :notes, :string

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def array_fields, do: @array_fields

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:enabled, :niche, :notes | @array_fields])
    |> normalize_text(:niche)
    |> normalize_text(:notes)
    |> normalize_arrays()
    |> validate_required([:tenant_id, :enabled])
    |> validate_length(:niche, max: 120)
    |> validate_length(:notes, max: 600)
    |> validate_array_fields()
    |> unique_constraint(:tenant_id)
    |> foreign_key_constraint(:tenant_id)
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) ->
        value
        |> String.trim()
        |> empty_to_nil()

      value ->
        value
    end)
  end

  defp normalize_arrays(changeset) do
    Enum.reduce(@array_fields, changeset, fn field, changeset ->
      update_change(changeset, field, fn
        values when is_list(values) ->
          values
          |> Enum.map(fn
            value when is_binary(value) -> String.trim(value)
            value -> value
          end)
          |> Enum.reject(&(&1 in ["", nil]))

        values ->
          values
      end)
    end)
  end

  defp validate_array_fields(changeset) do
    Enum.reduce(@array_fields, changeset, fn field, changeset ->
      validate_change(changeset, field, fn ^field, values ->
        cond do
          not is_list(values) ->
            [{field, "must be a list"}]

          length(values) > 8 ->
            [{field, "must include at most 8 items"}]

          Enum.any?(values, &(not is_binary(&1))) ->
            [{field, "must include only text items"}]

          Enum.any?(values, &(String.length(&1) > 180)) ->
            [{field, "must keep each item under 180 characters"}]

          true ->
            []
        end
      end)
    end)
  end

  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value
end
