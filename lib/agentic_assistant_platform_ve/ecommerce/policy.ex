defmodule AgenticAssistantPlatformVe.Ecommerce.Policy do
  @enforce_keys [:type, :title, :body]
  defstruct [:type, :title, :body, :url, :updated_at, metadata: %{}]

  @type t :: %__MODULE__{
          type: String.t(),
          title: String.t(),
          body: String.t(),
          url: String.t() | nil,
          updated_at: DateTime.t() | nil,
          metadata: map()
        }
end
