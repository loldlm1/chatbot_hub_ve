defmodule AgenticAssistantPlatformVeWeb.Api.V1.WidgetLogPrivacyTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  require Logger
  import ExUnit.CaptureLog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.AgentRuntime.WidgetFixtures, as: NativeWidget

  for parameter <- ~w(query q) do
    test "storefront #{parameter} text stays out of debug logs", %{conn: conn} do
      scope = scope_fixture()
      %{raw_token: token} = integration_key_fixture(scope, scopes: ["integration:catalog:read"])
      marker = "CONFIDENTIAL-NATIVE-SEARCH-BODY"
      level = Logger.level()

      try do
        Logger.configure(level: :debug)

        log =
          capture_log([level: :debug], fn ->
            Logger.debug("Native search safe debug marker")

            response =
              conn
              |> put_req_header("authorization", "Bearer " <> token)
              |> post("/api/v1/storefront/search", %{unquote(parameter) => marker})

            assert json_response(response, 200)["search"]["query"] == marker
          end)

        assert String.contains?(log, "Native search safe debug marker")
        refute String.contains?(log, marker), "Search text appeared in a debug log"
        refute String.contains?(log, token), "Search credential appeared in a debug log"
      after
        Logger.configure(level: level)
      end
    end
  end

  test "native widget request and persistence keep message bodies out of debug logs", %{
    conn: conn
  } do
    NativeWidget.enable()
    scope = scope_fixture()
    origin = "https://native-log-privacy.example.test"
    origin_fixture(scope, origin: origin)
    %{raw_token: token} = widget_key_fixture(scope)
    NativeWidget.start_worker(scope)
    {:ok, session} = Chat.start_session(scope, origin: origin)
    marker = "CONFIDENTIAL-NATIVE-WIDGET-BODY"
    level = Logger.level()

    try do
      Logger.configure(level: :debug)

      log =
        capture_log([level: :debug], fn ->
          Logger.debug("Native widget safe debug marker")

          response =
            conn
            |> put_req_header("authorization", "Bearer " <> token)
            |> put_req_header("origin", origin)
            |> post("/api/v1/widget/sessions/#{session.public_id}/messages", %{
              tenant_public_id: scope.tenant_public_id,
              message: marker
            })

          assert json_response(response, 201)["assistant_response"]["content_redacted"] ==
                   "Hola, puedo ayudarte."
        end)

      assert String.contains?(log, "Native widget safe debug marker")
      refute String.contains?(log, marker), "Native widget body appeared in a debug log"

      refute String.contains?(log, "Hola, puedo ayudarte."),
             "Assistant body appeared in a debug log"

      refute String.contains?(log, token), "Widget credential appeared in a debug log"
    after
      Logger.configure(level: level)
    end
  end
end
