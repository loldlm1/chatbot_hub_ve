defmodule AgenticAssistantPlatformVe.Operations.ModelAuditTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Operations.ModelAudit

  test "separates model-level support from endpoint-level support" do
    bypass = Bypass.open()

    Bypass.expect_once(bypass, "GET", "/models", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        Jason.encode!(%{
          "data" => [
            %{
              "id" => "demo/model:free",
              "supported_parameters" => [
                "reasoning",
                "tools",
                "tool_choice",
                "structured_outputs",
                "response_format"
              ]
            }
          ]
        })
      )
    end)

    Bypass.expect_once(bypass, "GET", "/models/demo/model%3Afree/endpoints", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        Jason.encode!(%{
          "data" => %{
            "endpoints" => [
              %{
                "provider_name" => "Provider A",
                "supported_parameters" => [
                  "reasoning",
                  "tools",
                  "tool_choice",
                  "structured_outputs",
                  "response_format"
                ]
              },
              %{
                "provider_name" => "Provider B",
                "supported_parameters" => ["reasoning", "tools"]
              }
            ]
          }
        })
      )
    end)

    assert {:ok, report} =
             ModelAudit.audit("demo/model:free",
               base_url: "http://localhost:#{bypass.port}"
             )

    assert report.model_supports_required_parameters
    assert report.model_missing_parameters == []
    assert report.endpoint_count == 2
    assert report.compatible_endpoint_count == 1

    assert Enum.at(report.endpoints, 1).missing_parameters == [
             "tool_choice",
             "structured_outputs",
             "response_format"
           ]
  end
end
