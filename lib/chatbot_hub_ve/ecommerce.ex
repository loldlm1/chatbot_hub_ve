defmodule ChatbotHubVe.Ecommerce do
  alias ChatbotHubVe.Ecommerce.HttpClient

  def health(connection, opts \\ []), do: provider().health(connection, opts)

  def profile(connection, opts \\ []), do: provider().profile(connection, opts)

  def list_products(connection, opts \\ []), do: provider().list_products(connection, opts)

  def get_product(connection, external_id, opts \\ []),
    do: provider().get_product(connection, external_id, opts)

  def list_policies(connection, opts \\ []), do: provider().list_policies(connection, opts)

  def live_facts(connection, products, opts \\ []),
    do: provider().live_facts(connection, products, opts)

  defp provider do
    Application.get_env(:chatbot_hub_ve, :ecommerce_provider, HttpClient)
  end
end
