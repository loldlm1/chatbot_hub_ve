defmodule AgenticAssistantPlatformVe.ProviderTransportFixture do
  @moduledoc false

  def model(provider \\ :openai) do
    struct!(AgenticAssistantPlatformVe.Providers.Model,
      tenant_id: 11,
      connection_id: 22,
      provider: provider,
      model: "gpt-4.1-mini"
    )
  end

  def options(bypass, provider \\ :openai) do
    connection = %{
      tenant_id: 11,
      id: 22,
      provider: provider,
      auth_mode: if(provider == :openai_codex, do: :oauth, else: :api_key),
      api_key: "synthetic-api-secret",
      access_token: "synthetic-oauth-secret",
      chatgpt_account_id: "synthetic-account",
      base_url: "http://localhost:#{bypass.port}/v1"
    }

    [resolve_connection: fn _model -> {:ok, connection} end, timeout: 5_000, trace: false]
  end

  def completion(content \\ "Hola", calls \\ []) do
    %{
      "id" => "fixture-response",
      "model" => "gpt-4.1-mini",
      "choices" => [
        %{
          "index" => 0,
          "message" => %{"role" => "assistant", "content" => content, "tool_calls" => calls},
          "finish_reason" => if(calls == [], do: "stop", else: "tool_calls")
        }
      ],
      "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3, "total_tokens" => 15}
    }
  end

  def json(conn, body, status \\ 200) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(body))
  end

  def frame(delta, finish_reason \\ nil) do
    %{
      "id" => "fixture-response",
      "model" => "gpt-4.1-mini",
      "choices" => [%{"index" => 0, "delta" => delta, "finish_reason" => finish_reason}]
    }
  end

  def sse(conn, frames, done? \\ true) do
    body =
      Enum.map_join(frames, "", fn frame ->
        event = if frame["type"], do: "event: #{frame["type"]}\n", else: ""
        event <> "data: " <> Jason.encode!(frame) <> "\n\n"
      end)

    body = if done?, do: body <> "data: [DONE]\n\n", else: body

    conn
    |> Plug.Conn.put_resp_content_type("text/event-stream")
    |> Plug.Conn.resp(200, body)
  end
end
