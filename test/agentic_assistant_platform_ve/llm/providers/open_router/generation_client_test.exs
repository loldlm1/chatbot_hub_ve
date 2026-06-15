defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.GenerationClientTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.GenerationClient
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "fetch/3 returns normalized generation accounting", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)

      assert conn.query_params["id"] == "gen_123"
      assert ["Bearer sk-test"] = Plug.Conn.get_req_header(conn, "authorization")

      json(conn, 200, %{
        "data" => %{
          "id" => "gen_123",
          "provider_name" => "Nebius",
          "finish_reason" => "stop",
          "native_tokens_prompt" => 100,
          "native_tokens_completion" => 20,
          "native_tokens_reasoning" => 7,
          "native_tokens_cached" => 12,
          "total_cost" => "0.000123",
          "generation_time" => 0.45
        }
      })
    end)

    assert {:ok, %Usage{} = usage} =
             GenerationClient.fetch("gen_123", "openai/gpt-oss-120b", opts(bypass))

    assert usage.input_tokens == 100
    assert usage.output_tokens == 20
    assert usage.provider_actual_cost_micros == 123
    assert usage.metadata["usage_source"] == "openrouter_generation"
    assert usage.metadata["generation_reconciliation_status"] == "succeeded"
    assert usage.metadata["generation_id"] == "gen_123"
    assert usage.metadata["generation_provider_name"] == "Nebius"
    assert usage.metadata["generation_finish_reason"] == "stop"
    assert usage.metadata["generation_latency_ms"] == 450
    assert usage.metadata["reasoning_tokens"] == 7
    assert usage.metadata["cached_tokens"] == 12
  end

  for status <- [401, 402, 404] do
    test "fetch/3 treats #{status} as non-retryable", %{bypass: bypass} do
      Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
        json(conn, unquote(status), %{"error" => %{"message" => "Nope"}})
      end)

      assert {:error, %Error{} = error} =
               GenerationClient.fetch("gen_123", "openai/gpt-oss-120b", opts(bypass))

      assert error.metadata["status"] == unquote(status)
      assert error.metadata["retryable"] == false
    end
  end

  for status <- [429, 500, 503] do
    test "fetch/3 treats #{status} as retryable", %{bypass: bypass} do
      Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
        json(conn, unquote(status), %{"error" => %{"message" => "Retry later"}})
      end)

      assert {:error, %Error{} = error} =
               GenerationClient.fetch("gen_123", "openai/gpt-oss-120b", opts(bypass))

      assert error.metadata["status"] == unquote(status)
      assert error.metadata["retryable"] == true
    end
  end

  test "fetch/3 rejects invalid payloads", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/generation", fn conn ->
      json(conn, 200, %{"data" => %{}})
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata}} =
             GenerationClient.fetch("gen_123", "openai/gpt-oss-120b", opts(bypass))

    assert metadata["retryable"] == false
  end

  test "fetch/3 returns retryable transport errors", %{bypass: bypass} do
    Bypass.down(bypass)

    assert {:error, %Error{} = error} =
             GenerationClient.fetch(
               "gen_123",
               "openai/gpt-oss-120b",
               opts(bypass)
             )

    assert error.metadata["retryable"] == true
  end

  defp opts(bypass) do
    [
      base_url: "http://localhost:#{bypass.port}",
      api_key: "sk-test",
      receive_timeout: 5_000
    ]
  end

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
