defmodule AgenticAssistantPlatformVeWeb.ConnCase do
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
  by setting `use AgenticAssistantPlatformVeWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint AgenticAssistantPlatformVeWeb.Endpoint

      use AgenticAssistantPlatformVeWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import AgenticAssistantPlatformVe.DataCase
      import AgenticAssistantPlatformVeWeb.ConnCase
      import AgenticAssistantPlatformVe.AccountsFixtures
      import AgenticAssistantPlatformVe.ApiKeysFixtures
      import AgenticAssistantPlatformVe.ChatFixtures
      import AgenticAssistantPlatformVe.EcommerceFixtures
      import AgenticAssistantPlatformVe.OrganizationsFixtures
      import AgenticAssistantPlatformVe.TenantsFixtures
      import AgenticAssistantPlatformVe.WidgetFixtures
    end
  end

  setup tags do
    AgenticAssistantPlatformVe.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  def log_in_operator(conn, operator) do
    token = AgenticAssistantPlatformVe.Accounts.generate_user_session_token(operator)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:operator_token, token)
  end
end
