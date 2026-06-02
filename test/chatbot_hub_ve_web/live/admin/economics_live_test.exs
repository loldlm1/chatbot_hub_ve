defmodule ChatbotHubVeWeb.Admin.EconomicsLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: false

  alias ChatbotHubVe.Usage

  test "admin can open the global economics calculator and save a scenario", %{conn: conn} do
    operator = admin_operator_fixture()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/economics")

    assert html =~ "Economics calculator"
    assert html =~ "Calculator workspace"
    assert html =~ "Margin benefit %"
    assert html =~ "Total messages"
    assert html =~ "Starter price"
    assert html =~ "Growth price"
    assert html =~ "Pro price"
    assert html =~ "Scenario estimate / turn"
    assert html =~ "Provider actual / turn"
    assert html =~ "Historical audit / turn"

    scenario_name = "Admin QA Scenario #{System.unique_integer([:positive])}"

    html =
      render_submit(view, "save_scenario", %{
        "calculator" => %{
          "name" => scenario_name,
          "provider" => "qa-provider",
          "model" => "qa-model",
          "currency" => "USD",
          "input_price_per_million" => "0.10000",
          "output_price_per_million" => "0.20000",
          "margin_benefit_percent" => "50",
          "mean_input_tokens" => "1000",
          "mean_output_tokens" => "500",
          "total_messages" => "5000",
          "active" => "true"
        }
      })

    assert html =~ "Pricing scenario saved."

    assert Enum.any?(Usage.list_pricing_scenarios(), fn scenario ->
             scenario.name == scenario_name and scenario.input_micros_per_million == 100_000 and
               scenario.output_micros_per_million == 200_000
           end)
  end

  test "viewer can inspect but cannot save pricing scenarios", %{conn: conn} do
    viewer = viewer_operator_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(viewer)
      |> live(~p"/admin/economics")

    html =
      render_submit(view, "save_scenario", %{
        "calculator" => %{
          "name" => "Viewer Scenario",
          "provider" => "viewer",
          "model" => "viewer-model",
          "currency" => "USD",
          "input_price_per_million" => "0.00001",
          "output_price_per_million" => "0.00001",
          "margin_benefit_percent" => "50",
          "mean_input_tokens" => "1",
          "mean_output_tokens" => "1",
          "total_messages" => "1",
          "active" => "true"
        }
      })

    assert html =~ "Viewer role cannot mutate admin data."
    refute Enum.any?(Usage.list_pricing_scenarios(), &(&1.name == "Viewer Scenario"))
  end
end
