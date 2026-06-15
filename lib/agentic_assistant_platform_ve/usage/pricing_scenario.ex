defmodule AgenticAssistantPlatformVe.Usage.PricingScenario do
  use Ecto.Schema

  import Ecto.Changeset

  @currencies ~w(USD)

  schema "usage_pricing_scenarios" do
    field :name, :string
    field :provider, :string
    field :model, :string
    field :currency, :string, default: "USD"
    field :input_micros_per_million, :integer
    field :output_micros_per_million, :integer
    field :margin_benefit_percent, :integer, default: 50
    field :active, :boolean, default: false
    field :metadata, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(scenario, attrs) do
    scenario
    |> cast(attrs, [
      :name,
      :provider,
      :model,
      :currency,
      :input_micros_per_million,
      :output_micros_per_million,
      :margin_benefit_percent,
      :active,
      :metadata
    ])
    |> normalize_text(:name)
    |> normalize_text(:provider)
    |> normalize_text(:model)
    |> normalize_text(:currency)
    |> validate_required([
      :name,
      :provider,
      :model,
      :currency,
      :input_micros_per_million,
      :output_micros_per_million,
      :margin_benefit_percent
    ])
    |> validate_length(:name, min: 2, max: 120)
    |> validate_length(:provider, min: 2, max: 80)
    |> validate_length(:model, min: 2, max: 160)
    |> validate_inclusion(:currency, @currencies)
    |> validate_number(:input_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:output_micros_per_million, greater_than_or_equal_to: 0)
    |> validate_number(:margin_benefit_percent,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 1_000
    )
    |> validate_change(:metadata, fn :metadata, metadata ->
      if is_map(metadata), do: [], else: [metadata: "must be a map"]
    end)
    |> unique_constraint(:name)
    |> unique_constraint([:provider, :model],
      name: :usage_pricing_scenarios_active_route_index
    )
    |> check_constraint(:input_micros_per_million,
      name: :usage_pricing_scenarios_nonnegative_check
    )
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end
end
