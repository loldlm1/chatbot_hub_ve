defmodule AgenticAssistantPlatformVe.Ecommerce.Provider do
  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Ecommerce.Health
  alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
  alias AgenticAssistantPlatformVe.Ecommerce.Policy
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage
  alias AgenticAssistantPlatformVe.Ecommerce.Profile

  @type result(value) :: {:ok, value} | {:error, Error.t()}
  @type product_identifier :: %{
          optional(:external_id) => String.t(),
          optional(:sku) => String.t()
        }

  @callback health(Connection.t(), keyword()) :: result(Health.t())
  @callback profile(Connection.t(), keyword()) :: result(Profile.t())
  @callback list_products(Connection.t(), keyword()) :: result(ProductPage.t())
  @callback get_product(Connection.t(), String.t(), keyword()) :: result(Product.t())
  @callback list_policies(Connection.t(), keyword()) :: result([Policy.t()])
  @callback live_facts(Connection.t(), [product_identifier()], keyword()) ::
              result([LiveFact.t()])
end
