defmodule AgenticAssistantPlatformVe.Assistant.EngineTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  import Mox
  alias AgenticAssistantPlatformVe.{Assistant, Providers}
  alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}
  alias AgenticAssistantPlatformVe.Providers.Cooldown
  setup :verify_on_exit!

  setup do
    scope = scope_fixture()

    {:ok, primary} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-secret"
      })

    bypass = Bypass.open()
    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: model.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-secret",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    %{
      scope: scope,
      primary: primary,
      bypass: bypass,
      opts: [resolve_connection: resolver, cooldown: cooldown, use_embeddings: false]
    }
  end

  test "native stream emits only projected deltas and persists the actual request receipt", ctx do
    parent = self()

    Bypass.expect_once(ctx.bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)
      assert body["stream"] == true

      assert Enum.map(body["tools"], & &1["function"]["name"]) |> Enum.sort() == [
               "read_product_facts",
               "search_products"
             ]

      sse(conn, [
        frame(%{"content" => "Hola"}),
        frame(%{"content" => " de prueba"}),
        %{"choices" => [], "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3}},
        frame(%{}, "stop")
      ])
    end)

    assert {:ok, result} =
             Assistant.run(
               ctx.scope,
               snapshot(ctx.scope),
               Keyword.put(ctx.opts, :on_event, fn event ->
                 send(parent, {:event, event})
                 :ok
               end)
             )

    assert result.text == "Hola de prueba"
    assert result.summary == nil
    assert result.citations == []
    assert_receive {:event, %{type: :delta, text: text} = event}
    assert text != ""
    assert Map.keys(event) |> Enum.sort() == [:text, :type]
    assert [request] = Repo.all(from r in RunRequest, where: r.run_id == ^result.run_id)
    assert request.status == "completed" and request.input_tokens == 12
    assert request.provider_cost == nil
    assert Repo.get!(Run, result.run_id).status == "completed"
  end

  test "BeamWeaver executes the read tool and then makes the next model call", ctx do
    parent = self()

    Bypass.expect(ctx.bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)

      if Enum.any?(body["messages"], &(&1["role"] == "tool")) do
        send(parent, :native_tool_result)
        sse(conn, [frame(%{"content" => "No hay coincidencias."}), frame(%{}, "stop")])
      else
        send(parent, :native_tool_request)

        call = %{
          "index" => 0,
          "id" => "call_search",
          "type" => "function",
          "function" => %{
            "name" => "search_products",
            "arguments" => Jason.encode!(%{"query" => "synthetic absent"})
          }
        }

        sse(conn, [frame(%{"tool_calls" => [call]}), frame(%{}, "tool_calls")])
      end
    end)

    assert {:ok, result} = Assistant.run(ctx.scope, claimed_snapshot(ctx.scope), ctx.opts)
    assert result.text == "No hay coincidencias."
    assert_receive :native_tool_request
    assert_receive :native_tool_result
    run = Repo.get!(Run, result.run_id)
    assert run.tool_calls == 1 and run.tool_rounds == 1
    assert Repo.aggregate(from(r in RunRequest, where: r.run_id == ^run.id), :count) == 2
  end

  test "an invalid tool batch fails closed without tool execution or another model call", ctx do
    Bypass.expect_once(ctx.bypass, fn conn ->
      call = %{
        "index" => 0,
        "id" => "call_write",
        "type" => "function",
        "function" => %{"name" => "checkout", "arguments" => "{}"}
      }

      sse(conn, [frame(%{"tool_calls" => [call]}), frame(%{}, "tool_calls")])
    end)

    assert {:error, :invalid_tool_call} = Assistant.run(ctx.scope, snapshot(ctx.scope), ctx.opts)
    assert [%Run{status: "failed", tool_calls: 0}] = Repo.all(Run)
  end

  test "foreign snapshots and missing provider configuration dispatch nothing", ctx do
    assert {:error, :forbidden} = Assistant.run(scope_fixture(), snapshot(ctx.scope), ctx.opts)
    own = scope_fixture()
    assert {:error, :provider_unavailable} = Assistant.run(own, snapshot(own), ctx.opts)
    assert Repo.all(RunRequest) == []
  end

  test "public delta sinks redact sensitive output even when matches span provider chunks", ctx do
    owner = self()

    Bypass.expect_once(ctx.bypass, fn conn ->
      parts = [
        "Correo: synthetic@",
        "example.com password",
        ": synthetic-",
        "private Bear",
        "er synthetic-token-value ",
        "hola"
      ]

      sse(conn, Enum.map(parts, &frame(%{"content" => &1})) ++ [frame(%{}, "stop")])
    end)

    assert {:ok, result} =
             Assistant.run(
               ctx.scope,
               snapshot(ctx.scope),
               Keyword.put(ctx.opts, :on_event, fn event ->
                 send(owner, {:privacy_event, event})
                 :ok
               end)
             )

    events = collect_privacy([])
    output = for %{type: :delta, text: text} <- events, into: "", do: text
    assert output == result.text
    refute output =~ "synthetic@example.com"
    refute output =~ "synthetic-private"
    refute output =~ "synthetic-token-value"
    assert output =~ "[EMAIL]" and output =~ "[REDACTED]" and output =~ "[TOKEN]"
  end

  test "run configuration hashes change when the selected model or enabled fallback changes",
       ctx do
    Bypass.expect(ctx.bypass, fn conn ->
      sse(conn, [frame(%{"content" => "Hola"}), frame(%{}, "stop")])
    end)

    {:ok, one} = Assistant.run(ctx.scope, snapshot(ctx.scope), ctx.opts)

    {:ok, _} =
      Providers.reconnect(ctx.scope, ctx.primary.id, %{model: "gpt-4.1-nano"}, %{
        "api_key" => "synthetic-secret"
      })

    {:ok, two} =
      Assistant.run(
        ctx.scope,
        %{snapshot(ctx.scope) | turn_public_id: "chat_turn_changed"},
        ctx.opts
      )

    refute Repo.get!(Run, one.run_id).config_hash == Repo.get!(Run, two.run_id).config_hash

    {:ok, fallback} =
      Providers.connect(
        ctx.scope,
        %{role: "fallback", auth_mode: "api_key", model: "openai/gpt-4.1-mini"},
        %{"api_key" => "synthetic-fallback"}
      )

    {:ok, _} = Providers.set_enabled(ctx.scope, fallback.id, true)

    {:ok, three} =
      Assistant.run(
        ctx.scope,
        %{snapshot(ctx.scope) | turn_public_id: "chat_turn_fallback"},
        ctx.opts
      )

    refute Repo.get!(Run, two.run_id).config_hash == Repo.get!(Run, three.run_id).config_hash
  end

  test "the native search/facts/answer loop returns only scoped current public citations", ctx do
    alias AgenticAssistantPlatformVe.{Catalog, Ecommerce}
    alias AgenticAssistantPlatformVe.Ecommerce.LiveFact
    setting = connection_setting_fixture(ctx.scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(
        ctx.scope,
        setting,
        ecommerce_product(external_id: "synthetic-loop", name: "Zapatos rojos", price_min: "4.00")
      )

    expect(Ecommerce.MockProvider, :live_facts, fn _, [%{external_id: "synthetic-loop"}], _ ->
      {:ok,
       [
         %LiveFact{
           external_id: "synthetic-loop",
           price: "0.00",
           currency: "USD",
           in_stock: false,
           purchasable: false,
           updated_at: ~U[2026-10-25 00:00:00Z]
         }
       ]}
    end)

    Bypass.expect(ctx.bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      messages = Jason.decode!(body)["messages"] |> Enum.filter(&(&1["role"] == "tool"))

      case messages do
        [] ->
          tool_response(conn, "search_products", %{"query" => "zapatos rojos"}, "call_search")

        [search] ->
          [found] = Jason.decode!(search["content"])["products"]

          tool_response(
            conn,
            "read_product_facts",
            %{"references" => [found["reference"]]},
            "call_facts"
          )

        [_, facts] ->
          [current] = Jason.decode!(facts["content"])["products"]
          assert current["price"] == "0.00" and current["purchasable"] == false
          sse(conn, [frame(%{"content" => "Precio actual: 0.00 USD."}), frame(%{}, "stop")])
      end
    end)

    session = chat_session_fixture(ctx.scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        ctx.scope,
        session.public_id,
        session.origin,
        "engine_actual_tool_loop",
        "Busco zapatos"
      )

    {:ok, _claimed, native_snapshot} =
      AgenticAssistantPlatformVe.Chat.TurnLifecycle.claim(ctx.scope, turn.id)

    owner = self()

    opts =
      Keyword.put(ctx.opts, :on_event, fn event ->
        send(owner, {:native_tool, event})
        :ok
      end)

    assert {:ok, result} = Assistant.run(ctx.scope, native_snapshot, opts)

    assert_receive {:native_tool,
                    %{type: :tool_status, name: "search_products", phase: :completed} = completed}

    assert Map.keys(completed) |> Enum.sort() == [:name, :phase, :type]

    assert_receive {:native_tool,
                    %{type: :tool_status, name: "read_product_facts", phase: :completed}}

    assert [citation] = result.citations
    assert citation["reference"] == "p_#{product.id}"
    assert citation["price"] == "0.00" and citation["purchasable"] == false
    refute inspect(citation) =~ "test-ecommerce-access-token"
    refute Map.has_key?(citation, "tenant_id")
    assert Repo.get!(Run, result.run_id).tool_calls == 2
    assert Repo.aggregate(from(r in RunRequest, where: r.run_id == ^result.run_id), :count) == 3
  end

  defp tool_response(conn, name, args, id) do
    call = %{
      "index" => 0,
      "id" => id,
      "type" => "function",
      "function" => %{"name" => name, "arguments" => Jason.encode!(args)}
    }

    sse(conn, [frame(%{"tool_calls" => [call]}), frame(%{}, "tool_calls")])
  end

  defp collect_privacy(events) do
    receive do
      {:privacy_event, event} -> collect_privacy(events ++ [event])
    after
      0 -> events
    end
  end

  defp claimed_snapshot(scope) do
    session = chat_session_fixture(scope)

    {:ok, turn, :created} =
      AgenticAssistantPlatformVe.Chat.submit_turn(
        scope,
        session.public_id,
        session.origin,
        "engine_persisted_input",
        "Consulta sintética"
      )

    {:ok, _claimed, snapshot} =
      AgenticAssistantPlatformVe.Chat.TurnLifecycle.claim(scope, turn.id)

    snapshot
  end

  defp snapshot(scope),
    do: %{
      tenant_id: scope.tenant_id,
      session_public_id: "chat_sess_engine",
      turn_public_id: "chat_turn_engine",
      attempt: 1,
      version: 1,
      last_sequence: 1,
      messages: [%{sequence: 1, role: "user", content_redacted: "Synthetic question"}]
    }
end
