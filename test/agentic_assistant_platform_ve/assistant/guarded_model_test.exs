defmodule AgenticAssistantPlatformVe.Assistant.GuardedModelTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture, only: [json: 2, completion: 0]

  alias AgenticAssistantPlatformVe.Assistant.ExecutionGuard
  alias AgenticAssistantPlatformVe.Providers.{Admission, Model}
  alias AgenticAssistantPlatformVe.Providers.Cooldown
  alias BeamWeaver.Agent.Middleware.Helpers
  alias BeamWeaver.Core.{ChatModel, Message}

  test "native fallback activates once and subsequent rounds stay on its connection" do
    scope = scope_fixture()

    primary = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    fallback = %{
      primary
      | connection_id: "fallback",
        provider: :openrouter,
        model: "openai/gpt-4.1-mini"
    }

    primary_http = Bypass.open()
    fallback_http = Bypass.open()
    parent = self()

    Bypass.expect_once(primary_http, fn conn ->
      send(parent, :primary_request)

      AgenticAssistantPlatformVe.ProviderTransportFixture.json(
        conn,
        %{"error" => %{"message" => "synthetic"}},
        429
      )
    end)

    Bypass.expect(fallback_http, fn conn ->
      send(parent, :fallback_request)
      json(conn, completion())
    end)

    resolver = fn model ->
      port = if model.connection_id == "primary", do: primary_http.port, else: fallback_http.port

      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic",
         base_url: "http://localhost:#{port}/v1"
       }}
    end

    admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})
    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    {:ok, guard} =
      ExecutionGuard.open(scope, [primary, fallback],
        admission: admission,
        cooldown: cooldown,
        resolve_connection: resolver
      )

    on_exit(fn -> ExecutionGuard.close(guard) end)

    request =
      BeamWeaver.Agent.ModelRequest.new(
        model: primary,
        messages: [Message.user("Synthetic")],
        model_opts: [context: %{assistant_guard: guard}]
      )

    middleware =
      BeamWeaver.Agent.Middleware.ModelFallback.new(
        fallbacks: [fallback],
        retry_on: fn error -> ExecutionGuard.allow_fallback?(guard, error.type) end
      )

    handler = fn request ->
      case ChatModel.invoke(request.model, request.messages, request.model_opts) do
        {:ok, message} -> {:ok, %BeamWeaver.Agent.ModelResponse{messages: [message]}}
        error -> BeamWeaver.Agent.Nodes.Model.Response.normalize_model_result(error)
      end
    end

    assert {:ok, _} =
             BeamWeaver.Agent.Middleware.ModelFallback.wrap_model_call(
               middleware,
               request,
               handler
             )

    assert {:ok, next} =
             ChatModel.invoke(primary, [Message.user("Synthetic next round")], request.model_opts)

    assert next.response_metadata.provider == :openrouter
    assert_receive :primary_request
    assert_receive :fallback_request
    assert_receive :fallback_request
    refute_receive :primary_request
    refute ExecutionGuard.allow_fallback?(guard, :provider_unavailable)
    assert ExecutionGuard.snapshot(guard).dispatched == 3
  end

  test "native fallback option filtering retains authority and both calls release admission" do
    scope = scope_fixture()

    primary = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    fallback = %{
      primary
      | connection_id: "fallback",
        provider: :openrouter,
        model: "openai/gpt-4.1-mini"
    }

    bypass = Bypass.open()
    parent = self()

    Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
      send(parent, :wire_request)
      json(conn, completion())
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic-private-key",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})

    {:ok, guard} =
      ExecutionGuard.open(scope, [primary, fallback],
        admission: admission,
        resolve_connection: resolver
      )

    on_exit(fn -> ExecutionGuard.close(guard) end)
    opts = [context: %{assistant_guard: guard}, trace: false]

    assert {:error, :forbidden} = ChatModel.invoke(fallback, [Message.user("Synthetic")], opts)
    refute_receive :wire_request
    assert {:ok, _} = ChatModel.invoke(primary, [Message.user("Synthetic input")], opts)
    assert ExecutionGuard.allow_fallback?(guard, :provider_unavailable)
    filtered = Helpers.call_options_for(opts, primary, fallback)
    assert filtered[:context] == opts[:context]
    assert {:ok, _} = ChatModel.invoke(fallback, [Message.user("Synthetic input")], filtered)
    assert_receive :wire_request
    assert_receive :wire_request
    assert ExecutionGuard.snapshot(guard).dispatched == 2
    assert {:ok, permit} = Admission.acquire(scope, name: admission)
    :ok = Admission.release(permit, name: admission)
  end

  test "malformed trusted context fails closed without falling back to transport options" do
    model = %Model{
      tenant_id: 1,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    assert {:error, %BeamWeaver.Core.Error{type: :forbidden}} =
             Model.invoke(model, [Message.user("Synthetic")],
               context: %{assistant_guard: "forged"}
             )
  end

  test "receiving provider text closes fallback cutover before outer event projection" do
    scope = scope_fixture()

    primary = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    fallback = %{primary | connection_id: "fallback", provider: :openrouter}
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      AgenticAssistantPlatformVe.ProviderTransportFixture.sse(conn, [
        AgenticAssistantPlatformVe.ProviderTransportFixture.frame(%{"content" => "Ho"}),
        AgenticAssistantPlatformVe.ProviderTransportFixture.frame(%{"content" => "la"}, "stop")
      ])
    end)

    resolver = fn model ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})

    {:ok, guard} =
      ExecutionGuard.open(scope, [primary, fallback],
        admission: admission,
        resolve_connection: resolver
      )

    on_exit(fn -> ExecutionGuard.close(guard) end)

    {:ok, stream} =
      ChatModel.stream_typed_events(primary, [Message.user("Synthetic")],
        context: %{assistant_guard: guard}
      )

    assert [%{event: %BeamWeaver.Stream.Events.Token{text: "Ho"}}] = Enum.take(stream, 1)
    assert ExecutionGuard.snapshot(guard).public_text

    assert {:error, %BeamWeaver.Core.Error{type: :forbidden}} =
             Model.invoke(fallback, [Message.user("Synthetic")],
               context: %{assistant_guard: guard}
             )

    refute ExecutionGuard.allow_fallback?(guard, :provider_unavailable)
  end

  test "a new Retry-After invalidates an already reserved pacing slot before wire dispatch" do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, fn conn ->
      send(parent, {:first_wire, self()})

      receive do
        :respond_limited -> :ok
      after
        5_000 -> raise "fixture barrier timeout"
      end

      conn
      |> Plug.Conn.put_resp_header("retry-after", "5")
      |> AgenticAssistantPlatformVe.ProviderTransportFixture.json(
        %{"error" => %{"message" => "synthetic"}},
        429
      )
    end)

    resolver = fn _ ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    admission = start_supervised!({Admission, name: nil, global_limit: 2, per_tenant_limit: 2})

    clock = fn ->
      send(parent, :pacing_operation)
      System.monotonic_time(:millisecond)
    end

    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 1_000, clock: clock})

    handles =
      for _ <- 1..2 do
        {:ok, handle} =
          ExecutionGuard.open(scope, [model],
            admission: admission,
            cooldown: cooldown,
            resolve_connection: resolver
          )

        on_exit(fn -> ExecutionGuard.close(handle) end)
        handle
      end

    [first, second] = handles
    task = Task.async(fn -> guarded_call(:invoke, model, first) end)
    assert_receive :pacing_operation
    assert_receive {:first_wire, responder}
    drain_pacing_operations()
    second_task = Task.async(fn -> guarded_call(:invoke, model, second) end)
    assert_receive :pacing_operation
    send(responder, :respond_limited)
    assert {:error, %BeamWeaver.Core.Error{type: :rate_limited}} = Task.await(task)
    assert {:error, %BeamWeaver.Core.Error{type: :provider_cooldown}} = Task.await(second_task)
    assert ExecutionGuard.snapshot(first).dispatched == 1
    assert ExecutionGuard.snapshot(second).dispatched == 0
  end

  test "sync rate-limit headers protect another conversation before the response body completes" do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: "primary",
      provider: :openai,
      model: "gpt-4.1-mini"
    }

    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, fn conn ->
      conn = conn |> Plug.Conn.put_resp_header("retry-after", "5") |> Plug.Conn.send_chunked(429)
      send(parent, {:headers_sent, self()})

      receive do
        :finish_body -> :ok
      after
        5_000 -> :ok
      end

      case Plug.Conn.chunk(conn, Jason.encode!(%{"error" => %{"message" => "synthetic"}})) do
        {:ok, conn} -> conn
        _ -> conn
      end
    end)

    resolver = fn _ ->
      {:ok,
       %{
         id: model.connection_id,
         tenant_id: scope.tenant_id,
         provider: model.provider,
         auth_mode: :api_key,
         api_key: "synthetic",
         base_url: "http://localhost:#{bypass.port}/v1"
       }}
    end

    admission = start_supervised!({Admission, name: nil, global_limit: 2, per_tenant_limit: 2})
    cooldown = start_supervised!({Cooldown, name: nil, min_gap_ms: 0})

    handles =
      for _ <- 1..2 do
        {:ok, handle} =
          ExecutionGuard.open(scope, [model],
            admission: admission,
            cooldown: cooldown,
            resolve_connection: resolver
          )

        on_exit(fn -> ExecutionGuard.close(handle) end)
        handle
      end

    [first, second] = handles
    task = Task.async(fn -> guarded_call(:invoke, model, first) end)
    assert_receive {:headers_sent, responder}

    on_exit(fn ->
      send(responder, :finish_body)
      if Process.alive?(task.pid), do: Process.exit(task.pid, :kill)
    end)

    assert await_cooldown(model, cooldown, 100)

    assert {:error, %BeamWeaver.Core.Error{type: :provider_cooldown}} =
             guarded_call(:invoke, model, second)

    assert ExecutionGuard.snapshot(second).dispatched == 0
    send(responder, :finish_body)
    assert {:error, %BeamWeaver.Core.Error{type: :rate_limited}} = Task.await(task)
  end

  for mode <- [:invoke, :stream] do
    @mode mode
    test "#{mode} preserves provider Retry-After across conversations without another wire" do
      scope = scope_fixture()

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: "primary",
        provider: :openai,
        model: "gpt-4.1-mini"
      }

      bypass = Bypass.open()

      Bypass.expect_once(bypass, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("retry-after", "5")
        |> AgenticAssistantPlatformVe.ProviderTransportFixture.json(
          %{"error" => %{"message" => "synthetic"}},
          429
        )
      end)

      resolver = fn _ ->
        {:ok,
         %{
           id: model.connection_id,
           tenant_id: scope.tenant_id,
           provider: model.provider,
           auth_mode: :api_key,
           api_key: "synthetic",
           base_url: "http://localhost:#{bypass.port}/v1"
         }}
      end

      admission = start_supervised!({Admission, name: nil, global_limit: 1, per_tenant_limit: 1})
      clock = start_supervised!({Agent, fn -> 0 end})

      cooldown =
        start_supervised!(
          {Cooldown, name: nil, clock: fn -> Agent.get(clock, & &1) end, min_gap_ms: 0}
        )

      handles =
        for _ <- 1..2 do
          {:ok, handle} =
            ExecutionGuard.open(scope, [model],
              admission: admission,
              cooldown: cooldown,
              resolve_connection: resolver
            )

          on_exit(fn -> ExecutionGuard.close(handle) end)
          handle
        end

      [first, second] = handles

      assert {:error, %BeamWeaver.Core.Error{type: :rate_limited}} =
               guarded_call(@mode, model, first)

      assert {:error, %BeamWeaver.Core.Error{type: :provider_cooldown}} =
               guarded_call(@mode, model, second)

      assert ExecutionGuard.snapshot(first).dispatched == 1
      assert ExecutionGuard.snapshot(second).dispatched == 0
      Agent.update(clock, fn _ -> 5_000 end)
      Bypass.expect_once(bypass, fn conn -> json(conn, completion()) end)

      assert {:ok, _} =
               ChatModel.invoke(model, [Message.user("Synthetic")],
                 context: %{assistant_guard: second}
               )
    end
  end

  defp guarded_call(:invoke, model, guard),
    do: ChatModel.invoke(model, [Message.user("Synthetic")], context: %{assistant_guard: guard})

  defp guarded_call(:stream, model, guard) do
    {:ok, stream} =
      ChatModel.stream_typed_events(model, [Message.user("Synthetic")],
        context: %{assistant_guard: guard}
      )

    events = Enum.map(stream, & &1.event)

    case Enum.find(events, &match?(%BeamWeaver.Stream.Events.Error{}, &1)) do
      %{error: reason} -> {:error, reason}
      _ -> {:ok, events}
    end
  end

  defp drain_pacing_operations do
    receive do
      :pacing_operation -> drain_pacing_operations()
    after
      0 -> :ok
    end
  end

  defp await_cooldown(_, _, 0), do: false

  defp await_cooldown(model, server, attempts) do
    if Cooldown.check(model, name: server) == {:error, :provider_cooldown} do
      true
    else
      Process.sleep(5)
      await_cooldown(model, server, attempts - 1)
    end
  end
end
