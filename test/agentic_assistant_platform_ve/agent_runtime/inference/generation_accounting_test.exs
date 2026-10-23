defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.GenerationAccountingTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.GenerationAccounting

  test "fixed HTTPS accounting preserves explicit zero and rejects missing or foreign generation cost" do
    for {body, expected} <- [
          {%{data: %{id: "owned-generation", total_cost: 0}},
           {:ok, %{id: "owned-generation", cost: 0}}},
          {%{data: %{id: "owned-generation"}}, {:error, :accounting_pending}},
          {%{data: %{id: "foreign-generation", total_cost: 0}}, {:error, :accounting_pending}}
        ] do
      plug = fn conn ->
        assert conn.scheme == :https
        assert conn.host == "openrouter.ai"
        assert conn.request_path == "/api/v1/generation"
        assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer PRIVATE"]
        Req.Test.json(conn, body)
      end

      assert GenerationAccounting.fetch(%{"api_key" => "PRIVATE"}, "owned-generation", plug: plug) ==
               expected
    end
  end

  test "authorization errors and oversized payloads remain bounded unavailable" do
    plug = fn conn -> Plug.Conn.send_resp(conn, 401, "private upstream detail") end

    assert {:error, :reauthorization_required} =
             GenerationAccounting.fetch(%{"api_key" => "PRIVATE"}, "owned-generation", plug: plug)

    large = fn conn -> Plug.Conn.send_resp(conn, 200, String.duplicate("x", 70_000)) end

    assert {:error, :accounting_pending} =
             GenerationAccounting.fetch(%{"api_key" => "PRIVATE"}, "owned-generation",
               plug: large
             )
  end

  test "accounting JSON retains decimal evidence across a whole-micro ceiling" do
    plug = fn conn ->
      Plug.Conn.send_resp(
        conn,
        200,
        ~s({"data":{"id":"owned-generation","total_cost":0.100000000000000005}})
      )
    end

    assert {:ok, result} =
             GenerationAccounting.fetch(%{"api_key" => "PRIVATE"}, "owned-generation", plug: plug)

    assert {:ok, 100_001} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Pricing.cost_micros(result.cost)
  end
end
