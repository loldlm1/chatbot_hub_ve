defmodule ChatbotHubVe.EcommerceTest do
  use ExUnit.Case, async: true

  import Mox

  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Ecommerce.Health

  setup :verify_on_exit!

  test "delegates to the configured provider behaviour" do
    ChatbotHubVe.Ecommerce.MockProvider
    |> expect(:health, fn :connection, [] ->
      {:ok, %Health{contract_version: "2026-05-07", status: "ok"}}
    end)

    assert {:ok, %Health{status: "ok"}} = Ecommerce.health(:connection)
  end
end
