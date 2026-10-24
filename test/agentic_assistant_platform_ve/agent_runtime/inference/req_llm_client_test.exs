defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClientTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ChatModel, ReqLLMClient}

  test "the final guard still rejects nonempty provider reasoning-content requests" do
    {:ok, model} =
      ChatModel.new(provider: :openai, model: "gpt-6-luna", auth: {:oauth, "PRIVATE"})

    body =
      Jason.encode!(%{
        model: "gpt-6-luna",
        input: [%{role: "user", content: "safe"}],
        stream: true,
        store: false,
        include: ["reasoning.encrypted_content"]
      })

    request = Finch.build(:post, "https://api.openai.com/v1/responses", [], body)

    assert_raise ArgumentError, "provider request rejected", fn ->
      ReqLLMClient.guard_request(model, request, [])
    end
  end

  test "every selectable native account reasoning effort survives the real Responses renderer" do
    for effort <- ~w(low medium high xhigh max) do
      {:ok, model} =
        ChatModel.new(
          provider: :openai,
          model: "gpt-6-luna",
          auth: {:oauth, "PRIVATE"},
          reasoning: effort
        )

      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      granted = [
        auth_mode: :oauth,
        access_token: "PRIVATE",
        reasoning_effort: effort,
        provider_options: [store: false]
      ]

      context =
        ReqLLM.Context.new([
          %ReqLLM.Message{role: :user, content: [ReqLLM.Message.ContentPart.text("safe")]}
        ])

      options =
        model
        |> ReqLLMClient.options(granted)
        |> Keyword.put(:on_finch_request, fn request ->
          try do
            ReqLLMClient.guard_request(model, request, granted)
          rescue
            ArgumentError ->
              flunk(
                "Synthetic exact renderer mismatch: #{inspect(Jason.decode!(IO.iodata_to_binary(request.body)))}"
              )
          end
        end)

      assert {:ok, request, _, _} =
               ReqLLM.Streaming.FinchClient.build_stream_request(
                 ReqLLM.Providers.OpenAI,
                 descriptor,
                 context,
                 options,
                 ReqLLM.Finch
               )

      body = Jason.decode!(request.body)
      assert body["reasoning"]["effort"] == effort
      assert :ok = ChatModel.validate_exact(model, request.body, granted)
    end
  end

  defmodule Catalog do
    use BeamWeaver.Core.Tool
    def name(_), do: "catalog"
    def description(_), do: "Read the synthetic catalog"

    def input_schema(_),
      do: %{
        type: "object",
        properties: %{query: %{type: "string"}},
        required: ["query"],
        additionalProperties: false
      }

    def invoke(_, _, _), do: {:error, :not_executable_in_provider}
  end

  defmodule FormatRenderer do
    def stream(model, context, opts) do
      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      provider =
        if model.provider == :openai,
          do: ReqLLM.Providers.OpenAI,
          else: ReqLLM.Providers.OpenRouter

      options =
        ReqLLMClient.options(model, opts)
        |> Keyword.put(:on_finch_request, fn request ->
          send(
            opts[:test_owner],
            {:renderer_body, model.provider, Jason.decode!(IO.iodata_to_binary(request.body))}
          )

          ReqLLMClient.guard_request(model, request, opts)
        end)

      {:ok, request, _, _} =
        ReqLLM.Streaming.FinchClient.build_stream_request(
          provider,
          descriptor,
          context,
          options,
          ReqLLM.Finch
        )

      send(opts[:test_owner], {:native_format_request, Jason.decode!(request.body)})

      {:ok,
       [
         ReqLLM.StreamEvent.new(:text_delta, "{}"),
         ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
           provider_meta: %{"status" => "completed"}
         })
       ], fn _ -> :ok end}
    rescue
      error ->
        send(
          opts[:test_owner],
          {:renderer_error, model.provider, error.__struct__, Exception.message(error)}
        )

        {:error, :renderer_failed}
    end
  end

  test "native model callbacks preserve the exact schema through both real renderers" do
    format = %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "memory",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "properties" => %{},
          "required" => [],
          "additionalProperties" => false
        }
      }
    }

    formats = [
      format,
      AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract.response_format(),
      AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryValidationContract.response_format()
    ]

    for format <- formats,
        {provider, id, auth} <- [
          {:openai, "fixture", {:oauth, "PRIVATE"}},
          {:openai, "fixture", {:api_key, "PRIVATE"}},
          {:openrouter, "openai/fixture", {:api_key, "PRIVATE"}}
        ] do
      {:ok, model} =
        ChatModel.new(
          provider: provider,
          model: id,
          auth: auth,
          reasoning: "low",
          client: FormatRenderer
        )

      result =
        ChatModel.invoke(model, [BeamWeaver.Core.Message.user("safe")],
          response_format: format,
          test_owner: self()
        )

      case result do
        {:ok, _} ->
          :ok

        _ ->
          rendered =
            receive do
              {:renderer_error, p, class, message} -> {p, class, message}
              {:renderer_body, p, body} -> {p, body}
            after
              0 -> :no_rendered_body
            end

          flunk("Synthetic schema renderer rejected: #{inspect(rendered)}")
      end

      assert_receive {:native_format_request, body}

      if provider == :openai do
        assert body["text"]["format"] == Map.put(format["json_schema"], "type", "json_schema")
      else
        assert body["response_format"] == format
      end

      changed =
        if provider == :openai,
          do: put_in(body, ["text", "format", "name"], "other"),
          else: put_in(body, ["response_format", "json_schema", "name"], "other")

      assert {:error, :invalid_exact_request} =
               ChatModel.validate_exact(model, Jason.encode!(changed), response_format: format)
    end
  end

  test "every OpenRouter reasoning selector must match the exact selection" do
    {:ok, model} =
      ChatModel.new(
        provider: :openrouter,
        model: "openai/exact",
        auth: {:api_key, "PRIVATE"},
        reasoning: "low"
      )

    base = %{
      "model" => "openai/exact",
      "stream" => true,
      "messages" => [],
      "provider" => %{
        "allow_fallbacks" => false,
        "require_parameters" => true,
        "data_collection" => "deny"
      },
      "reasoning_effort" => "low"
    }

    assert :ok = ChatModel.validate_exact(model, Jason.encode!(base))

    for reasoning <- [
          %{"effort" => "high"},
          %{"effort" => "low", "max_tokens" => 1000},
          %{"enabled" => true}
        ] do
      assert {:error, :invalid_exact_request} =
               ChatModel.validate_exact(
                 model,
                 Jason.encode!(Map.put(base, "reasoning", reasoning))
               )
    end
  end

  test "actual ReqLLM renderers preserve public tool schema and forced choice for both providers" do
    for {provider, id, provider_module} <- [
          {:openai, "fixture", ReqLLM.Providers.OpenAI},
          {:openrouter, "openai/fixture", ReqLLM.Providers.OpenRouter}
        ] do
      auth = if provider == :openai, do: {:oauth, "PRIVATE"}, else: {:api_key, "PRIVATE"}
      {:ok, model} = ChatModel.new(provider: provider, model: id, auth: auth, reasoning: "low")
      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      auth_opts =
        if provider == :openai,
          do: [auth_mode: :oauth, access_token: "PRIVATE"],
          else: [api_key: "PRIVATE"]

      granted =
        [
          tools: [Catalog],
          tool_choice: :required,
          reasoning_effort: "low",
          provider_options: [store: false]
        ] ++ auth_opts

      context =
        ReqLLM.Context.new([
          %ReqLLM.Message{role: :user, content: [ReqLLM.Message.ContentPart.text("safe")]}
        ])

      options =
        ReqLLMClient.options(model, granted)
        |> Keyword.put(:on_finch_request, fn request ->
          try do
            ReqLLMClient.guard_request(model, request, granted)
          rescue
            ArgumentError ->
              flunk(
                "Synthetic renderer mismatch: #{provider} #{inspect(Jason.decode!(IO.iodata_to_binary(request.body)))}"
              )
          end
        end)

      assert {:ok, request, _, _} =
               ReqLLM.Streaming.FinchClient.build_stream_request(
                 provider_module,
                 descriptor,
                 context,
                 options,
                 ReqLLM.Finch
               )

      body = Jason.decode!(request.body)
      assert body["tool_choice"] == "required"
      assert :ok = ChatModel.validate_exact(model, request.body, granted)
      assert [%{"type" => "function"}] = Enum.map(body["tools"], &Map.take(&1, ["type"]))
      if provider == :openai, do: refute(Map.has_key?(body, "max_output_tokens"))
    end
  end

  test "an exact inline model selects the public Responses surface without catalog substitution" do
    assert Code.ensure_loaded?(ReqLLMClient)
    {:ok, model} = ChatModel.new(provider: :openai, model: "gpt-6-luna", auth: {:oauth, "SECRET"})
    {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))
    assert descriptor.id == "gpt-6-luna"
    assert {:ok, plan} = ReqLLM.RequestPlan.build(descriptor, :chat, [])
    assert plan.api_module == ReqLLM.Providers.OpenAI.ResponsesAPI
  end

  test "the last wire guard removes generated SIWC token defaults and requires the public TLS endpoint" do
    assert Code.ensure_loaded?(ReqLLMClient)
    {:ok, model} = ChatModel.new(provider: :openai, model: "gpt-6-luna", auth: {:oauth, "SECRET"})

    body =
      Jason.encode!(%{
        model: "gpt-6-luna",
        input: [%{role: "user", content: "Hi"}],
        stream: true,
        store: false,
        max_output_tokens: 4096
      })

    request =
      Finch.build(
        :post,
        "https://api.openai.com/v1/responses",
        [{"authorization", "Bearer SECRET"}],
        body
      )

    guarded = ReqLLMClient.guard_request(model, request, [])
    refute Map.has_key?(Jason.decode!(guarded.body), "max_output_tokens")
    assert guarded.headers == request.headers

    for url <- [
          "http://api.openai.com/v1/responses",
          "https://chatgpt.com/backend-api/codex/responses",
          "https://evil.example/v1/responses"
        ] do
      assert_raise ArgumentError, ~r/provider request rejected/, fn ->
        ReqLLMClient.guard_request(model, Finch.build(:post, url, [], body), [])
      end
    end
  end

  test "validated canonical requests retain their exact persisted bytes" do
    assert Code.ensure_loaded?(ReqLLMClient)
    {:ok, model} = ChatModel.new(provider: :openai, model: "gpt-6-luna", auth: {:oauth, "SECRET"})
    exact = "{ \"stream\":true, \"model\":\"gpt-6-luna\",\"input\":[], \"store\":false }"
    request = Finch.build(:post, "https://api.openai.com/v1/responses", [], "generated")
    assert ReqLLMClient.guard_request(model, request, exact_body: exact).body == exact

    assert_raise ArgumentError, fn ->
      ReqLLMClient.guard_request(model, request, exact_body: ~s({"model":"other"}))
    end
  end

  test "API requests reject provider-hosted tools and alternate model routes" do
    {:ok, model} =
      ChatModel.new(provider: :openrouter, model: "openai/exact", auth: {:api_key, "PRIVATE"})

    base = %{"model" => "openai/exact", "stream" => true, "messages" => []}

    for extra <- [
          %{"plugins" => [%{"id" => "web"}]},
          %{"models" => ["other"]},
          %{"route" => "fallback"}
        ] do
      assert {:error, :invalid_exact_request} =
               ChatModel.validate_exact(model, Jason.encode!(Map.merge(base, extra)))
    end
  end
end
