defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.MetadataClientTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.MetadataClient

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "lists models with optional bearer auth", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/models", fn conn ->
      assert ["Bearer sk-test"] = Plug.Conn.get_req_header(conn, "authorization")

      json(conn, 200, %{
        "data" => [
          %{"id" => "openai/gpt-oss-120b", "name" => "GPT OSS 120B"}
        ]
      })
    end)

    assert {:ok, [%{"id" => "openai/gpt-oss-120b"}]} =
             MetadataClient.list_models(base_url: base_url(bypass), api_key: "sk-test")
  end

  test "fetches encoded model endpoint metadata", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/models/demo/model%3Afree/endpoints", fn conn ->
      json(conn, 200, %{
        "data" => %{
          "endpoints" => [
            %{"provider_name" => "Provider A", "supported_parameters" => ["tools"]}
          ]
        }
      })
    end)

    assert {:ok, [%{"provider_name" => "Provider A"}]} =
             MetadataClient.list_model_endpoints("demo/model:free", base_url: base_url(bypass))
  end

  test "returns safe not found errors", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/models/missing/model/endpoints", fn conn ->
      json(conn, 404, %{"error" => %{"message" => "missing"}})
    end)

    assert {:error, %Error{type: :invalid_request, message: message, metadata: metadata}} =
             MetadataClient.list_model_endpoints("missing/model", base_url: base_url(bypass))

    assert message == "OpenRouter metadata resource was not found"
    assert metadata["status"] == 404
    assert metadata["request_path"] == "/models/missing/model/endpoints"
  end

  test "returns safe http errors without exposing API keys", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/models", fn conn ->
      json(conn, 500, %{"error" => %{"message" => "server saw sk-secret"}})
    end)

    assert {:error, %Error{type: :provider_unavailable, metadata: metadata} = error} =
             MetadataClient.list_models(base_url: base_url(bypass), api_key: "sk-secret")

    assert metadata["status"] == 500
    refute inspect(error) =~ "sk-secret"
  end

  test "returns invalid payload errors", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/models", fn conn ->
      json(conn, 200, %{"data" => %{"bad" => true}})
    end)

    assert {:error, %Error{type: :invalid_response, message: message}} =
             MetadataClient.list_models(base_url: base_url(bypass))

    assert message == "OpenRouter metadata payload was invalid"
  end

  test "returns transport errors safely", %{bypass: bypass} do
    Bypass.down(bypass)

    assert {:error, %Error{type: :provider_unavailable, metadata: metadata} = error} =
             MetadataClient.list_models(base_url: base_url(bypass), receive_timeout: 20)

    assert metadata["transport_reason"]
    refute inspect(error) =~ "authorization"
  end

  defp base_url(bypass), do: "http://localhost:#{bypass.port}"

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
