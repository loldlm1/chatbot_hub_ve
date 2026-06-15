defmodule AgenticAssistantPlatformVe.Ecommerce.Health do
  @enforce_keys [:contract_version, :status]
  defstruct [:contract_version, :status, :checked_at, metadata: %{}]

  @type t :: %__MODULE__{
          contract_version: String.t(),
          status: String.t(),
          checked_at: DateTime.t() | nil,
          metadata: map()
        }
end
