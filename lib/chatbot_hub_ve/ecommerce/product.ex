defmodule ChatbotHubVe.Ecommerce.Product do
  @enforce_keys [:contract_version, :external_id, :name, :status, :updated_at, :checksum]
  defstruct [
    :contract_version,
    :external_id,
    :locale,
    :slug,
    :name,
    :description,
    :sku,
    :status,
    :purchasable,
    :in_stock,
    :currency,
    :price_min,
    :price_max,
    :popularity_score,
    :updated_at,
    :checksum,
    :url,
    variant_ids: [],
    categories: [],
    tags: [],
    options: [],
    image_urls: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          contract_version: String.t(),
          external_id: String.t(),
          variant_ids: [String.t()],
          locale: String.t() | nil,
          slug: String.t() | nil,
          name: String.t(),
          description: String.t() | nil,
          sku: String.t() | nil,
          categories: [String.t()],
          tags: [String.t()],
          options: [map()],
          status: String.t(),
          purchasable: boolean() | nil,
          in_stock: boolean() | nil,
          currency: String.t() | nil,
          price_min: String.t() | nil,
          price_max: String.t() | nil,
          popularity_score: String.t() | nil,
          updated_at: DateTime.t(),
          checksum: String.t(),
          url: String.t() | nil,
          image_urls: [String.t()],
          metadata: map()
        }
end
