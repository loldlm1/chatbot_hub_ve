defmodule AgenticAssistantPlatformVeWeb.Api.V1.OrganizationWidgetControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Tenants

  defmodule NativeCatalogClient do
    def stream(_, context, opts) do
      alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement}
      permit = Keyword.fetch!(opts, :dispatch_permit)
      {:ok, _} = Router.start(permit, Keyword.fetch!(opts, :lease), "SYNTHETIC-ORG-REQUEST")

      events =
        case Enum.find(context.messages, &(&1.role == :tool)) do
          nil ->
            [
              ReqLLM.StreamEvent.new(:tool_call, %{
                id: "org-catalog",
                name: "catalog_search",
                arguments: %{"query" => "zapatos rojos"}
              })
            ]

          tool ->
            %{"products" => products} =
              tool.content |> Enum.map_join(&(&1.text || "")) |> Jason.decode!()

            references = Enum.map(products, &Map.fetch!(&1, "reference"))

            text =
              Jason.encode!(%{
                answer_text: "Zapatos rojos disponibles para revisar.",
                card_mode: "related",
                selected_citation_keys: references
              })

            [ReqLLM.StreamEvent.new(:text_delta, text)]
        end

      events =
        events ++
          [
            ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
              provider_meta: %{"status" => "completed"}
            })
          ]

      {:ok, events, fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  defmodule NativeExecutor do
    def run(lease),
      do: AgenticAssistantPlatformVe.AgentRuntime.Runner.run(lease, client: NativeCatalogClient)
  end

  describe "organization widget CORS" do
    test "allows configured organization origins for preflight requests", %{conn: conn} do
      %{organization: organization, origin: origin} = organization_widget_setup()

      conn =
        conn
        |> put_req_header("origin", origin)
        |> options(
          "/api/v1/organization_widget/sessions?organization_public_id=#{organization.public_id}"
        )

      assert response(conn, 204) == ""
      assert get_resp_header(conn, "access-control-allow-origin") == [origin]

      assert get_resp_header(conn, "access-control-allow-headers") == [
               "authorization, content-type, x-widget-parent-origin"
             ]
    end

    test "rejects direct preflight parent-origin spoofing", %{conn: conn} do
      %{organization: organization, origin: origin} = organization_widget_setup()

      conn =
        conn
        |> put_req_header("origin", "https://evil.example.com")
        |> put_req_header("x-widget-parent-origin", origin)
        |> options(
          "/api/v1/organization_widget/sessions?organization_public_id=#{organization.public_id}"
        )

      assert response(conn, 403) == ""
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end
  end

  describe "POST /api/v1/organization_widget/sessions" do
    test "creates an organization runtime session with safe public JSON", %{conn: conn} do
      %{
        organization: organization,
        runtime_scope: runtime_scope,
        origin: origin,
        raw_token: raw_token
      } = organization_widget_setup()

      conn =
        conn
        |> organization_widget_headers(raw_token, origin)
        |> post("/api/v1/organization_widget/sessions", %{
          organization_public_id: organization.public_id,
          anonymous_ref: "org_anon_123",
          metadata: %{
            locale: "es-VE",
            external_visitor_id: "visitor_123",
            user_agent: "not stored"
          }
        })

      assert %{"session" => session_json, "messages" => [], "turns" => []} =
               json_response(conn, 201)

      assert get_resp_header(conn, "access-control-allow-origin") == [origin]
      assert String.starts_with?(session_json["id"], "chat_sess_")
      assert session_json["status"] == "active"
      assert session_json["origin"] == origin
      assert session_json["anonymous_ref"] == "org_anon_123"

      assert session_json["metadata"] == %{
               "external_visitor_id" => "visitor_123",
               "locale" => "es-VE"
             }

      refute Map.has_key?(session_json, "tenant_id")
      refute Map.has_key?(session_json, "organization_id")
      refute Map.has_key?(session_json, "assistant_id")
      refute Map.has_key?(session_json, "database_id")

      assert Chat.get_session_by_public_id(runtime_scope, session_json["id"])
      refute inspect(session_json) =~ raw_token
    end

    test "requires organization public id and a valid organization widget token", %{conn: conn} do
      %{origin: origin, raw_token: raw_token} = organization_widget_setup()

      conn =
        conn
        |> organization_widget_headers(raw_token, origin)
        |> post("/api/v1/organization_widget/sessions", %{})

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
    end

    test "rejects disallowed organization origins", %{conn: conn} do
      %{organization: organization, raw_token: raw_token} = organization_widget_setup()

      conn =
        conn
        |> organization_widget_headers(raw_token, "https://evil.example.com")
        |> post("/api/v1/organization_widget/sessions", %{
          organization_public_id: organization.public_id
        })

      assert %{"error" => %{"code" => "unauthorized"}} = json_response(conn, 401)
    end

    test "resumes only from the original widget origin", %{conn: conn} do
      %{organization: organization, origin: origin, raw_token: raw_token} =
        organization_widget_setup()

      other_origin = "https://other.mall.example.com"
      organization_origin_fixture(organization, origin: other_origin)

      created_conn =
        conn
        |> organization_widget_headers(raw_token, origin)
        |> post("/api/v1/organization_widget/sessions", %{
          organization_public_id: organization.public_id
        })

      %{"session" => %{"id" => session_id}} = json_response(created_conn, 201)

      conn =
        build_conn()
        |> organization_widget_headers(raw_token, other_origin)
        |> post("/api/v1/organization_widget/sessions", %{
          organization_public_id: organization.public_id,
          session_id: session_id
        })

      assert %{"error" => %{"code" => "not_found"}} = json_response(conn, 404)
    end
  end

  describe "POST /api/v1/organization_widget/sessions/:session_id/turns/stream" do
    test "returns grounded product cards across scoped organization tenants", %{conn: conn} do
      %{
        organization: organization,
        origin: origin,
        raw_token: raw_token,
        tenant: tenant,
        member_tenant: member_tenant,
        outside_tenant: outside_tenant
      } = organization_widget_setup()

      Mox.set_mox_global()

      Mox.stub(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn _, _, _ ->
        {:error, :synthetic_live_unavailable}
      end)

      AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures.configure(:agent_runtime,
        enabled: true,
        executor: NativeExecutor
      )

      AgenticAssistantPlatformVe.AgentRuntime.WidgetFixtures.start_owned_worker(
        {:organization, organization.id}
      )

      created_conn =
        conn
        |> organization_widget_headers(raw_token, origin)
        |> post("/api/v1/organization_widget/sessions", %{
          organization_public_id: organization.public_id
        })

      %{"session" => %{"id" => session_id}} = json_response(created_conn, 201)

      conn =
        build_conn()
        |> organization_widget_headers(raw_token, origin)
        |> post("/api/v1/organization_widget/sessions/#{session_id}/turns/stream", %{
          organization_public_id: organization.public_id,
          client_turn_id: "org_widget_turn_123",
          message: "Busco zapatos rojos"
        })

      body = response(conn, 200)
      assert body =~ "event: completed"

      completed = sse_payload(body, "completed")
      assert completed["assistant_response"]["role"] == "assistant"
      assert completed["assistant_response"]["content_redacted"] =~ "Zapatos rojos"

      grounding = completed["grounding"]
      assert grounding["presentation"]["mode"] in ["recommended", "related"]

      citations = grounding["citations"]
      titles = Enum.map(citations, & &1["title"])
      source_store_ids = Enum.map(citations, & &1["source_store_id"])
      store_names = Enum.map(citations, & &1["store_name"])

      assert Enum.any?(titles, &(&1 in ["Zapatos rojos principal", "Zapatos rojos sucursal"]))
      refute "Zapatos rojos externo" in titles

      assert Enum.any?(source_store_ids, &(&1 in ["store-main", "store-member"]))
      refute "store-outside" in source_store_ids

      assert Enum.any?(store_names, &(&1 in [tenant.name, member_tenant.name]))
      refute outside_tenant.name in store_names

      payload_text = inspect(completed)
      refute payload_text =~ raw_token
      refute payload_text =~ "tenant_id"
      refute payload_text =~ "organization_id"
      refute payload_text =~ "assistant_id"
      refute payload_text =~ "ecommerce_connection_setting_id"
      refute payload_text =~ "prod_outside"
    end
  end

  defp organization_widget_setup do
    tenant = tenant_fixture(name: "Principal VE")
    member_tenant = tenant_fixture(name: "Sucursal VE")
    outside_tenant = tenant_fixture(name: "Externa VE")
    scope = Tenants.scope_for_tenant(tenant)
    member_scope = Tenants.scope_for_tenant(member_tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture(name: "Mall Central")
    origin = "https://mall.example.com"

    organization_tenant_fixture(organization, tenant)
    organization_tenant_fixture(organization, member_tenant)
    organization_origin_fixture(organization, origin: origin)

    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, scope.tenant_id)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_scope.tenant_id)

    setting = connection_setting_fixture(scope, source_store_id: "store-main")
    member_setting = connection_setting_fixture(member_scope, source_store_id: "store-member")
    outside_setting = connection_setting_fixture(outside_scope, source_store_id: "store-outside")

    {:ok, {:inserted, _document}} =
      Catalog.upsert_product(
        scope,
        setting,
        ecommerce_product(
          external_id: "prod_main",
          name: "Zapatos rojos principal",
          description: "Zapatos livianos rojos para caminar"
        )
      )

    {:ok, {:inserted, _document}} =
      Catalog.upsert_product(
        member_scope,
        member_setting,
        ecommerce_product(
          external_id: "prod_member",
          name: "Zapatos rojos sucursal",
          description: "Zapatos rojos deportivos disponibles"
        )
      )

    {:ok, {:inserted, _document}} =
      Catalog.upsert_product(
        outside_scope,
        outside_setting,
        ecommerce_product(
          external_id: "prod_outside",
          name: "Zapatos rojos externo",
          description: "Zapatos rojos fuera del mall"
        )
      )

    %{raw_token: raw_token} = organization_widget_key_fixture(organization)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    %{
      organization: organization,
      assistant: assistant,
      runtime_scope: runtime_scope,
      tenant: tenant,
      member_tenant: member_tenant,
      outside_tenant: outside_tenant,
      origin: origin,
      raw_token: raw_token
    }
  end

  defp organization_widget_headers(conn, raw_token, origin) do
    conn
    |> put_req_header("authorization", "Bearer #{raw_token}")
    |> put_req_header("origin", origin)
  end

  defp sse_payload(body, event_name) do
    body
    |> String.split("\n\n", trim: true)
    |> Enum.find_value(fn event_text ->
      if event_text =~ "event: #{event_name}" do
        event_text
        |> String.split("\n", trim: true)
        |> Enum.find_value(fn
          "data: " <> json -> Jason.decode!(json)
          _line -> nil
        end)
      end
    end)
  end
end
