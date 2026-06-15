defmodule AgenticAssistantPlatformVe.Ecommerce.Profile do
  @enforce_keys [:contract_version, :store_id, :name]
  defstruct [:contract_version, :store_id, :name, :url, :locale, :currency, metadata: %{}]

  @type t :: %__MODULE__{
          contract_version: String.t(),
          store_id: String.t(),
          name: String.t(),
          url: String.t() | nil,
          locale: String.t() | nil,
          currency: String.t() | nil,
          metadata: map()
        }
end
