defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClientTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ChatModel, ReqLLMClient}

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
