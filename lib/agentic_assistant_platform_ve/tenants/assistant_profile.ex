defmodule AgenticAssistantPlatformVe.Tenants.AssistantProfile do
  @moduledoc """
  Bounded tenant-authored store expertise for assistant prompting.

  The profile describes broad store decision guidance, not exact product facts
  and not a free-form prompt override. Exact products, SKUs, prices, stock,
  brands, and compatibility facts belong in catalog/RAG/live-facts layers.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @array_fields ~w(
    customer_segments
    jobs_to_be_done
    language_guidance
    selection_dimensions
    disambiguation_policy
    niche_boundaries
  )a

  @field_semantics %{
    store_domain: "One short store domain or niche label.",
    customer_segments: "Broad buyer groups and experience levels.",
    jobs_to_be_done: "Common outcomes customers try to achieve.",
    language_guidance: "Regional wording, typo tolerance, and incomplete technical terms.",
    selection_dimensions: "Dimensions that usually matter for a safe recommendation.",
    disambiguation_policy: "When to ask and which missing details matter.",
    niche_boundaries: "Store-specific unsupported claims or risky assumptions.",
    operator_notes: "Internal admin notes; not compiled into runtime prompts by default."
  }

  schema "tenant_assistant_profiles" do
    field :enabled, :boolean, default: false
    field :store_domain, :string
    field :customer_segments, {:array, :string}, default: []
    field :jobs_to_be_done, {:array, :string}, default: []
    field :language_guidance, {:array, :string}, default: []
    field :selection_dimensions, {:array, :string}, default: []
    field :disambiguation_policy, {:array, :string}, default: []
    field :niche_boundaries, {:array, :string}, default: []
    field :operator_notes, :string

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def array_fields, do: @array_fields
  def field_semantics, do: @field_semantics

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:enabled, :store_domain, :operator_notes | @array_fields])
    |> normalize_text(:store_domain)
    |> normalize_text(:operator_notes)
    |> normalize_arrays()
    |> validate_required([:tenant_id, :enabled])
    |> validate_length(:store_domain, max: 120)
    |> validate_length(:operator_notes, max: 600)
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
