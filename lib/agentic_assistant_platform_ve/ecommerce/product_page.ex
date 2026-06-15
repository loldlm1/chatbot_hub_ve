defmodule AgenticAssistantPlatformVe.Ecommerce.ProductPage do
  alias AgenticAssistantPlatformVe.Ecommerce.Product

  @enforce_keys [:contract_version, :products]
  defstruct [
    :contract_version,
    :next_cursor,
    :previous_cursor,
    :page_size,
    :total_count,
    products: [],
    has_more: false
  ]

  @type t :: %__MODULE__{
          contract_version: String.t(),
          products: [Product.t()],
          next_cursor: String.t() | nil,
          previous_cursor: String.t() | nil,
          has_more: boolean(),
          page_size: pos_integer() | nil,
          total_count: non_neg_integer() | nil
        }
end
