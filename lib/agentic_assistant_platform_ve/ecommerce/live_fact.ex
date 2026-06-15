defmodule AgenticAssistantPlatformVe.Ecommerce.LiveFact do
  @enforce_keys [:external_id, :updated_at]
  defstruct [
    :external_id,
    :sku,
    :in_stock,
    :available_quantity,
    :purchasable,
    :available,
    :currency,
    :price,
    :reference_currency,
    :reference_price,
    :exchange_rate,
    :exchange_rate_updated_at,
    :price_updated_at,
    :updated_at,
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          external_id: String.t(),
          sku: String.t() | nil,
          in_stock: boolean() | nil,
          available_quantity: non_neg_integer() | nil,
          purchasable: boolean() | nil,
          available: boolean() | nil,
          currency: String.t() | nil,
          price: String.t() | nil,
          reference_currency: String.t() | nil,
          reference_price: String.t() | nil,
          exchange_rate: String.t() | nil,
          exchange_rate_updated_at: DateTime.t() | nil,
          price_updated_at: DateTime.t() | nil,
          updated_at: DateTime.t(),
          metadata: map()
        }
end
