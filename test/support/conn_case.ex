defmodule ChatbotHubVeWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use ChatbotHubVeWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint ChatbotHubVeWeb.Endpoint

      use ChatbotHubVeWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import ChatbotHubVeWeb.ConnCase
      import ChatbotHubVe.AccountsFixtures
      import ChatbotHubVe.ApiKeysFixtures
      import ChatbotHubVe.ChatFixtures
      import ChatbotHubVe.EcommerceFixtures
      import ChatbotHubVe.OrganizationsFixtures
      import ChatbotHubVe.TenantsFixtures
      import ChatbotHubVe.WidgetFixtures
    end
  end

  setup tags do
    ChatbotHubVe.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  def log_in_operator(conn, operator) do
    token = ChatbotHubVe.Accounts.generate_user_session_token(operator)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:operator_token, token)
  end
end
