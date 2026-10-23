defmodule AgenticAssistantPlatformVeWeb.Api.V1.WidgetControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  use Oban.Testing, repo: AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.Chat.StreamEvent
  alias AgenticAssistantPlatformVe.Tenants

  setup do
    AgenticAssistantPlatformVe.AgentRuntime.WidgetFixtures.enable()
    :ok
  end

  describe "widget CORS" do
    test "allows configured tenant origins for preflight requests", %{conn: conn} do
      %{tenant: tenant, origin: origin} = widget_setup()

      conn =
        conn
        |> put_req_header("origin", origin)
        |> options("/api/v1/widget/sessions?tenant_public_id=#{tenant.public_id}")

      assert response(conn, 204) == ""
      assert get_resp_header(conn, "access-control-allow-origin") == [origin]

      assert get_resp_header(conn, "access-control-allow-headers") == [
               "authorization, content-type, x-widget-parent-origin"
             ]
    end

    test "rejects unapproved origins for preflight requests", %{conn: conn} do
      %{tenant: tenant} = widget_setup()

      conn =
        conn
        |> put_req_header("origin", "https://evil.example.com")
        |> options("/api/v1/widget/sessions?tenant_public_id=#{tenant.public_id}")

      assert response(conn, 403) == ""
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end

    test "does not allow parent-origin spoofing during direct preflight", %{conn: conn} do
      %{tenant: tenant, origin: origin} = widget_setup()

      conn =
        conn
        |> put_req_header("origin", "https://evil.example.com")
        |> put_req_header("x-widget-parent-origin", origin)
        |> options("/api/v1/widget/sessions?tenant_public_id=#{tenant.public_id}")

      assert response(conn, 403) == ""
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end
  end

  describe "POST /api/v1/widget/sessions" do
    test "creates an anonymous session with widget auth and safe public JSON", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{
          tenant_public_id: tenant.public_id,
          anonymous_ref: "anon_123",
          metadata: %{
            locale: "es-VE",
            external_visitor_id: "visitor_123",
            user_agent: "not stored"
          }
        })

      assert %{"session" => session_json} = json_response(conn, 201)
      assert get_resp_header(conn, "access-control-allow-origin") == [origin]
      assert String.starts_with?(session_json["id"], "chat_sess_")
      assert session_json["status"] == "active"
      assert session_json["origin"] == origin
      assert session_json["anonymous_ref"] == "anon_123"

      assert session_json["metadata"] == %{
               "external_visitor_id" => "visitor_123",
               "locale" => "es-VE"
             }

      refute Map.has_key?(session_json, "tenant_id")
      refute Map.has_key?(session_json, "database_id")

      assert Chat.get_session_by_public_id(scope, session_json["id"])
    end

    test "creates iframe sessions using the effective parent origin", %{conn: conn} do
      %{tenant: tenant, origin: origin, raw_token: raw_token} = widget_setup()

      conn =
        conn
        |> iframe_widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"session" => session_json} = json_response(conn, 201)
      assert session_json["origin"] == origin
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end

    test "rejects iframe sessions from disallowed parent origins", %{conn: conn} do
      %{tenant: tenant, raw_token: raw_token} = widget_setup()

      conn =
        conn
        |> iframe_widget_headers(raw_token, "https://evil.example.com")
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
    end

    test "resumes an existing session when session_id is supplied", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{
          tenant_public_id: tenant.public_id,
          session_id: session.public_id
        })

      assert %{"session" => session_json} = json_response(conn, 200)
      assert session_json["id"] == session.public_id
    end

    test "rejects missing authorization safely", %{conn: conn} do
      %{tenant: tenant, origin: origin} = widget_setup()

      conn =
        conn
        |> put_req_header("origin", origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized", "message" => "Unauthorized"}} =
               json_response(conn, 401)
    end

    test "rejects unapproved origins without returning CORS headers", %{conn: conn} do
      %{tenant: tenant, raw_token: raw_token} = widget_setup()

      conn =
        conn
        |> widget_headers(raw_token, "https://evil.example.com")
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end

    test "rejects wrong token types, revoked tokens, and disabled tenants", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin} = widget_setup()
      %{raw_token: integration_token} = integration_key_fixture(scope)

      wrong_type_conn =
        conn
        |> widget_headers(integration_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(wrong_type_conn, 401)

      %{api_key: revoked_key, raw_token: revoked_token} = widget_key_fixture(scope)
      assert {:ok, _revoked_key} = ApiKeys.revoke_key(scope, revoked_key.id)

      revoked_conn =
        build_conn()
        |> widget_headers(revoked_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(revoked_conn, 401)

      disabled = widget_setup()
      assert {:ok, _tenant} = Tenants.disable_tenant(disabled.tenant)

      disabled_conn =
        build_conn()
        |> widget_headers(disabled.raw_token, disabled.origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: disabled.tenant.public_id})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(disabled_conn, 401)
    end

    test "rate limits repeated session creation for a widget client" do
      %{tenant: tenant, origin: origin, raw_token: raw_token} = widget_setup()

      for attempt <- 1..10 do
        conn =
          build_conn()
          |> widget_headers(raw_token, origin)
          |> post("/api/v1/widget/sessions", %{
            tenant_public_id: tenant.public_id,
            anonymous_ref: "anon_#{attempt}"
          })

        assert %{"session" => _session} = json_response(conn, 201)
      end

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "rate_limited"}} = json_response(conn, 429)
      assert [_retry_after] = get_resp_header(conn, "retry-after")
    end
  end

  describe "GET /api/v1/widget/sessions/:session_id" do
    test "uses a separate bounded bucket for session snapshots" do
      original_limits =
        Application.fetch_env!(:agentic_assistant_platform_ve, :widget_rate_limits)

      Application.put_env(
        :agentic_assistant_platform_ve,
        :widget_rate_limits,
        original_limits
        |> Keyword.put(:session_create, scale: :timer.minutes(10), limit: 1)
        |> Keyword.put(:session_snapshot, scale: :timer.minutes(10), limit: 1)
      )

      on_exit(fn ->
        Application.put_env(:agentic_assistant_platform_ve, :widget_rate_limits, original_limits)
      end)

      %{tenant: tenant, origin: origin, raw_token: raw_token} = widget_setup()

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"session" => %{"id" => session_id}} = json_response(conn, 201)

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions", %{tenant_public_id: tenant.public_id})

      assert %{"error" => %{"code" => "rate_limited"}} = json_response(conn, 429)

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> get("/api/v1/widget/sessions/#{session_id}?tenant_public_id=#{tenant.public_id}")

      assert %{"session" => %{"id" => ^session_id}} = json_response(conn, 200)

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> get("/api/v1/widget/sessions/#{session_id}?tenant_public_id=#{tenant.public_id}")

      assert %{"error" => %{"code" => "session_snapshot_rate_limited"}} =
               json_response(conn, 429)
    end

    test "resumes an existing public session id", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> get(
          "/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}"
        )

      assert %{"session" => session_json} = json_response(conn, 200)
      assert session_json["id"] == session.public_id
      assert session_json["origin"] == origin
    end

    test "does not resume sessions from another allowed storefront origin", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      other_origin = "https://other-store.example.com"
      origin_fixture(scope, origin: other_origin)
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, other_origin)
        |> get(
          "/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}"
        )

      assert %{"error" => %{"code" => "not_found"}} = json_response(conn, 404)
    end

    test "returns recent redacted messages for route reload restore", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{message: _message}} =
               Chat.append_user_message(
                 scope,
                 session,
                 "Reach me at ana@example.com with token #{raw_token}"
               )

      assert {:ok, %{message: _assistant}} =
               Chat.append_assistant_message(
                 scope,
                 session,
                 "Puedo ayudarte con disponibilidad.",
                 metadata: %{
                   "provider" => "fake",
                   "model" => "fake:test",
                   "estimated_cost_micros" => 10,
                   "grounding" => %{
                     "retrieval_trace_public_id" => "rag_trace_hidden",
                     "citations" => [
                       %{
                         "key" => "P1",
                         "title" => "Zapatos rojos",
                         "url" => "https://store.example.com/products/zapatos",
                         "ecommerce_connection_setting_id" => scope.tenant_id,
                         "tenant_id" => scope.tenant_id
                       }
                     ]
                   }
                 }
               )

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> get(
          "/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}"
        )

      assert %{"messages" => [user_json, assistant_json]} = json_response(conn, 200)
      assert user_json["role"] == "user"
      assert user_json["content_redacted"] =~ "[EMAIL]"
      assert user_json["content_redacted"] =~ "[TOKEN]"
      assert assistant_json["role"] == "assistant"
      assert assistant_json["content_redacted"] == "Puedo ayudarte con disponibilidad."

      assert assistant_json["metadata"] == %{
               "grounding" => %{
                 "citations" => [
                   %{
                     "title" => "Zapatos rojos",
                     "url" => "https://store.example.com/products/zapatos"
                   }
                 ]
               }
             }

      assert user_json["metadata"] == %{}
      refute inspect(assistant_json) =~ "provider"
      refute inspect(assistant_json) =~ "estimated_cost_micros"
      refute inspect(assistant_json) =~ "retrieval_trace_public_id"
      refute inspect(assistant_json) =~ "ecommerce_connection_setting_id"
      refute inspect(assistant_json) =~ "#{scope.tenant_id}"
      refute inspect(json_response(conn, 200)) =~ raw_token
    end

    test "returns safe recent failed turn metadata for explicit retry recovery", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Necesito ayuda",
                 client_turn_id: "widget_turn_restore_123"
               )

      assert {:ok, _turn} =
               turn
               |> AgenticAssistantPlatformVe.Chat.Turn.update_changeset(%{
                 status: "failed",
                 public_status: "failed",
                 error_type: "timeout",
                 error_message: "Provider timed out",
                 metadata: %{
                   "provider_retry" => %{
                     "cooldown_ms" => 30_000,
                     "source" => "fallback"
                   }
                 }
               })
               |> AgenticAssistantPlatformVe.Repo.update()

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> get(
          "/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}"
        )

      assert %{"turns" => [turn_json]} = json_response(conn, 200)
      assert turn_json["id"] == turn.public_id
      assert turn_json["status"] == "failed"
      assert turn_json["public_status"] == "failed"
      assert turn_json["error"]["code"] == "assistant_unavailable"
      assert turn_json["error"]["retry_after_ms"] == 30_000
      refute inspect(turn_json) =~ "Necesito ayuda"
    end
  end

  describe "POST /api/v1/widget/sessions/:session_id/messages" do
    test "stores a redacted user message and returns a native assistant response", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/messages", %{
          tenant_public_id: tenant.public_id,
          message: "Reach me at ana@example.com with token aapv_wgt_abc123XYZ",
          metadata: %{locale: "es-VE", user_agent: "not stored"}
        })

      assert %{"message" => message_json, "assistant_response" => assistant_json} =
               json_response(conn, 201)

      assert message_json["role"] == "user"
      assert message_json["sequence"] == 1
      assert message_json["content_redacted"] =~ "[EMAIL]"
      assert message_json["content_redacted"] =~ "[TOKEN]"
      refute message_json["content_redacted"] =~ "ana@example.com"
      refute message_json["content_redacted"] =~ "aapv_wgt_abc123XYZ"
      assert message_json["metadata"] == %{"locale" => "es-VE"}
      refute inspect(message_json) =~ raw_token

      assert assistant_json["role"] == "assistant"
      assert assistant_json["sequence"] == 2
      assert assistant_json["content_redacted"] == "Hola, puedo ayudarte."
      assert assistant_json["metadata"]["provider"] == "openai"
      assert assistant_json["metadata"]["model"] == "synthetic/memory"
      refute inspect(assistant_json) =~ raw_token
      refute Map.has_key?(assistant_json, "id")

      assert [stored_message, stored_assistant] = Chat.list_recent_messages(scope, session)
      assert stored_message.content_redacted == message_json["content_redacted"]
      assert stored_assistant.content_redacted == assistant_json["content_redacted"]
    end

    test "rejects missing messages with a safe error", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/messages", %{
          tenant_public_id: tenant.public_id,
          message: " "
        })

      assert %{"error" => %{"code" => "message_required"}} = json_response(conn, 422)
    end

    test "returns a safe assistant unavailable error when provider configuration fails", %{
      conn: conn
    } do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures.configure(:agent_runtime,
        enabled: false
      )

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/messages", %{
          tenant_public_id: tenant.public_id,
          message: "Necesito una recomendacion de productos"
        })

      assert %{"error" => %{"code" => "assistant_unavailable"}} = json_response(conn, 503)
      refute inspect(json_response(conn, 503)) =~ raw_token
      refute Enum.any?(Chat.list_recent_messages(scope, session), &(&1.role == "assistant"))
    end
  end

  describe "POST /api/v1/widget/sessions/:session_id/messages/stream" do
    test "streams safe SSE events and stores the final assistant response", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/messages/stream", %{
          tenant_public_id: tenant.public_id,
          message: "Hola"
        })

      body = response(conn, 200)
      assert get_resp_header(conn, "content-type") == ["text/event-stream; charset=utf-8"]
      assert body =~ "event: message_started"
      assert body =~ "event: completed"
      assert body =~ "assistant_response"
      refute body =~ "tool_activity_text"
      refute body =~ raw_token

      assert [user_message, assistant_message] = Chat.list_recent_messages(scope, session)
      assert user_message.role == "user"
      assert assistant_message.role == "assistant"
    end

    test "rate limits repeated stream submissions" do
      original_limits =
        Application.fetch_env!(:agentic_assistant_platform_ve, :widget_rate_limits)

      Application.put_env(
        :agentic_assistant_platform_ve,
        :widget_rate_limits,
        Enum.reduce(
          [:message_stream, :message_session, :message_create, :message_tenant],
          original_limits,
          fn key, limits ->
            Keyword.update!(limits, key, &Keyword.put(&1, :scale, :timer.minutes(10)))
          end
        )
      )

      on_exit(fn ->
        Application.put_env(:agentic_assistant_platform_ve, :widget_rate_limits, original_limits)
      end)

      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      for attempt <- 1..10 do
        conn =
          build_conn()
          |> widget_headers(raw_token, origin)
          |> post("/api/v1/widget/sessions/#{session.public_id}/messages/stream", %{
            tenant_public_id: tenant.public_id,
            message: "Hola #{attempt}"
          })

        assert response(conn, 200) =~ "event: completed"
      end

      conn =
        build_conn()
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/messages/stream", %{
          tenant_public_id: tenant.public_id,
          message: "Hola limite"
        })

      assert %{"error" => %{"code" => "rate_limited"}} = json_response(conn, 429)
    end
  end

  describe "POST /api/v1/widget/sessions/:session_id/turns/stream" do
    test "streams fallback tool activity for an active durable tool turn without storing it as assistant text",
         %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Busco herramientas",
                 client_turn_id: "widget_turn_stream_tool_progress_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      assert {:ok, tool_turn} =
               TurnLifecycle.update_public_status(scope, running_turn, "tool_running")

      Task.start(fn ->
        Process.sleep(300)

        {:ok, %{message: assistant_message}} =
          Chat.append_assistant_message(scope, session, "Listo para revisar opciones.")

        {:ok, completed_turn} =
          TurnLifecycle.mark_completed(scope, tool_turn, assistant_message, runtime_warnings: [])

        TurnEvents.broadcast(
          completed_turn,
          StreamEvent.completed(
            %Response{
              content: assistant_message.content_redacted,
              provider: "test",
              model: "test",
              usage: %AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage{}
            },
            %{"assistant_message" => assistant_message, "grounding" => %{}}
          )
        )
      end)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/turns/stream", %{
          tenant_public_id: tenant.public_id,
          message: "Busco herramientas",
          client_turn_id: "widget_turn_stream_tool_progress_123"
        })

      body = response(conn, 200)
      assert body =~ "event: tool_call"
      assert body =~ "event: completed"
      assert body =~ "Estoy revisando informacion disponible para responder mejor."
      assert body =~ "Listo para revisar opciones."

      assert [_user_message, assistant_message] = Chat.list_recent_messages(scope, session)
      assert assistant_message.role == "assistant"
      assert assistant_message.content_redacted == "Listo para revisar opciones."
    end

    test "streams safe workflow progress without private prompt or tool payloads", %{
      conn: conn
    } do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Busco herramientas",
                 client_turn_id: "widget_turn_stream_workflow_progress_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      assert {:ok, progress_turn} =
               TurnLifecycle.update_public_status(
                 scope,
                 running_turn,
                 "thinking",
                 ToolActivity.progress_metadata("planning")
               )

      Task.start(fn ->
        Process.sleep(300)

        TurnEvents.broadcast(
          progress_turn,
          TurnEvents.progress_event("checking_catalog", %{
            "provider_body" => "secret provider payload",
            "tool_args" => %{"token" => "aapv_wgt_private"}
          })
        )

        {:ok, %{message: assistant_message}} =
          Chat.append_assistant_message(scope, session, "Listo para revisar opciones.")

        {:ok, completed_turn} =
          TurnLifecycle.mark_completed(scope, progress_turn, assistant_message,
            runtime_warnings: []
          )

        TurnEvents.broadcast(
          completed_turn,
          StreamEvent.completed(
            %Response{
              content: assistant_message.content_redacted,
              provider: "test",
              model: "test",
              usage: %AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage{}
            },
            %{"assistant_message" => assistant_message, "grounding" => %{}}
          )
        )
      end)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/turns/stream", %{
          tenant_public_id: tenant.public_id,
          message: "Busco herramientas",
          client_turn_id: "widget_turn_stream_workflow_progress_123"
        })

      body = response(conn, 200)
      assert body =~ "event: message_started"
      assert body =~ "event: workflow_progress"
      assert body =~ "event: completed"
      assert body =~ ~s("phase_id":"planning")
      assert body =~ ~s("label":"Organizando la mejor respuesta")
      assert body =~ ~s("phase_id":"checking_catalog")
      refute body =~ "secret provider payload"
      refute body =~ "aapv_wgt_private"
      refute body =~ raw_token
    end

    test "replays an already-completed durable turn without adding another user message", %{
      conn: conn
    } do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Hola",
                 client_turn_id: "widget_turn_stream_123"
               )

      assert {:ok, _} = Chat.run_widget_turn(scope, turn)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post("/api/v1/widget/sessions/#{session.public_id}/turns/stream", %{
          tenant_public_id: tenant.public_id,
          message: "Hola de nuevo",
          client_turn_id: "widget_turn_stream_123"
        })

      body = response(conn, 200)
      assert body =~ "event: completed"
      assert body =~ turn.public_id
      refute body =~ "\"provider\""

      assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == [
               "user",
               "assistant"
             ]
    end
  end

  describe "POST /api/v1/widget/sessions/:session_id/turns/:turn_id/cancel" do
    test "requests cancellation for a running turn with widget auth and safe JSON", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Deten esto",
                 client_turn_id: "widget_turn_cancel_api_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)
      assert :ok = TurnEvents.subscribe(running_turn)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post(
          "/api/v1/widget/sessions/#{session.public_id}/turns/#{running_turn.public_id}/cancel",
          %{tenant_public_id: tenant.public_id}
        )

      response = json_response(conn, 202)

      assert %{
               "status" => "cancelling",
               "turn" => %{
                 "id" => turn_id,
                 "status" => "running",
                 "cancellation_requested" => true
               }
             } = response

      assert turn_id == running_turn.public_id

      assert_receive {:chat_turn_event, ^turn_id, _, %StreamEvent{type: :cancelling}}, 200

      assert updated_turn = Chat.get_turn(scope, running_turn.id)
      assert updated_turn.status == "running"
      assert updated_turn.metadata["cancellation_requested"] == true
      assert updated_turn.metadata["cancellation_source"] == "widget"
      refute inspect(response) =~ raw_token
    end

    test "does not let another tenant cancel a turn", %{conn: conn} do
      %{scope: scope, origin: origin} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Deten esto",
                 client_turn_id: "widget_turn_cancel_tenant_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      other = widget_setup()

      conn =
        conn
        |> widget_headers(other.raw_token, other.origin)
        |> post(
          "/api/v1/widget/sessions/#{session.public_id}/turns/#{running_turn.public_id}/cancel",
          %{tenant_public_id: other.tenant.public_id}
        )

      assert %{"error" => %{"code" => "not_found"}} = json_response(conn, 404)
      refute Chat.get_turn(scope, running_turn.id).metadata["cancellation_requested"]
    end

    test "keeps completed turns terminal when cancellation arrives late", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Ya respondido",
                 client_turn_id: "widget_turn_cancel_terminal_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      assert {:ok, %{message: assistant_message}} =
               Chat.append_assistant_message(scope, session, "Listo")

      assert {:ok, completed_turn} =
               TurnLifecycle.mark_completed(scope, running_turn, assistant_message,
                 runtime_warnings: []
               )

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> post(
          "/api/v1/widget/sessions/#{session.public_id}/turns/#{completed_turn.public_id}/cancel",
          %{tenant_public_id: tenant.public_id}
        )

      assert %{"status" => "terminal", "turn" => %{"status" => "completed"}} =
               json_response(conn, 202)

      assert updated_turn = Chat.get_turn(scope, completed_turn.id)
      assert updated_turn.status == "completed"
      refute updated_turn.metadata["cancellation_requested"]
    end

    test "session snapshot keeps cancelling turns active and retry-free", %{conn: conn} do
      %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
      session = chat_session_fixture(scope, origin: origin)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Deten esta respuesta",
                 client_turn_id: "widget_turn_cancel_snapshot_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      assert {:ok, _cancelling_turn} =
               Chat.cancel_widget_turn(scope, session.public_id, running_turn.public_id)

      conn =
        conn
        |> widget_headers(raw_token, origin)
        |> get(
          "/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}"
        )

      assert %{"turns" => [turn_json]} = json_response(conn, 200)
      assert turn_json["id"] == running_turn.public_id
      assert turn_json["status"] == "running"
      assert turn_json["public_status"] == "searching"
      assert turn_json["cancellation_requested"] == true
      refute Map.has_key?(turn_json, "error")
      refute inspect(turn_json) =~ raw_token
    end
  end

  test "session snapshot exposes redacted active tool activity only for active turns", %{
    conn: conn
  } do
    %{tenant: tenant, scope: scope, origin: origin, raw_token: raw_token} = widget_setup()
    session = chat_session_fixture(scope, origin: origin)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito limpiar una poceta",
               client_turn_id: "widget_snapshot_tool_progress_123",
               enqueue?: false
             )

    secret_text =
      "Voy a revisar opciones para ana@example.com con Bearer aapv_wgt_secretWidgetToken y " <>
        String.duplicate("detalles ", 40)

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    assert {:ok, tool_turn} =
             TurnLifecycle.update_public_status(scope, running_turn, "tool_running", %{
               "tool_activity_text" => secret_text
             })

    conn =
      conn
      |> widget_headers(raw_token, origin)
      |> get("/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}")

    assert %{"turns" => [turn_json]} = json_response(conn, 200)
    assert turn_json["id"] == tool_turn.public_id
    assert turn_json["public_status"] == "tool_running"
    assert turn_json["tool_activity_text"] =~ "[EMAIL]"
    assert turn_json["tool_activity_text"] =~ "[TOKEN]"

    assert turn_json["workflow_progress"] == %{
             "phase_id" => "checking_catalog",
             "label" => "Consultando el catalogo",
             "state" => "active"
           }

    assert String.length(turn_json["tool_activity_text"]) <= 140
    refute inspect(turn_json) =~ "ana@example.com"
    refute inspect(turn_json) =~ "aapv_wgt_secretWidgetToken"

    {:ok, %{message: assistant_message}} =
      Chat.append_assistant_message(scope, session, "Respuesta final.")

    assert {:ok, _completed_turn} =
             TurnLifecycle.mark_completed(scope, tool_turn, assistant_message,
               runtime_warnings: []
             )

    conn =
      build_conn()
      |> widget_headers(raw_token, origin)
      |> get("/api/v1/widget/sessions/#{session.public_id}?tenant_public_id=#{tenant.public_id}")

    assert %{"turns" => [completed_turn_json]} = json_response(conn, 200)
    assert completed_turn_json["public_status"] == "completed"
    refute Map.has_key?(completed_turn_json, "tool_activity_text")
    refute Map.has_key?(completed_turn_json, "workflow_progress")
  end

  defp widget_setup(opts \\ []) do
    tenant = tenant_fixture(Keyword.get(opts, :tenant_attrs, %{}))
    scope = Tenants.scope_for_tenant(tenant)
    AgenticAssistantPlatformVe.AgentRuntime.WidgetFixtures.start_worker(scope)
    origin = Keyword.get(opts, :origin, unique_origin())
    origin_fixture(scope, origin: origin)
    %{api_key: api_key, raw_token: raw_token} = widget_key_fixture(scope)

    %{
      tenant: tenant,
      scope: scope,
      origin: origin,
      api_key: api_key,
      raw_token: raw_token
    }
  end

  defp widget_headers(conn, raw_token, origin) do
    conn
    |> put_req_header("authorization", "Bearer #{raw_token}")
    |> put_req_header("origin", origin)
  end

  defp iframe_widget_headers(conn, raw_token, parent_origin) do
    conn
    |> put_req_header("authorization", "Bearer #{raw_token}")
    |> put_req_header("origin", "http://www.example.com")
    |> put_req_header("x-widget-parent-origin", parent_origin)
  end
end
