defmodule ChatbotHubVe.Ecommerce.LiveFact do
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
          updated_at: DateTime.t(),
          metadata: map()
        }
end
