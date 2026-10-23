defmodule AgenticAssistantPlatformVeWeb.Admin.ProviderConnectionsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections

  test "owner enables the fixed fallback allowance and revoked authority cannot toggle it", %{
    conn: conn
  } do
    owner = operator_fixture()
    tenant = tenant_fixture()
    {:ok, view, _} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")

    html =
      view
      |> element("#provider-scope-form")
      |> render_submit(%{"scope" => "tenant:#{tenant.id}"})

    assert html =~ "OpenRouter extra allowance"
    assert html =~ "USD 10"
    assert html =~ "Disabled"
    html = view |> element("#fallback-toggle") |> render_click()
    assert html =~ "Enabled"
    Accounts.disable_user(owner)
    html = view |> element("#fallback-toggle") |> render_click()
    assert html =~ "Provider action unavailable"

    assert Repo.get!(
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Allowances.Policy,
             tenant.id
           ).enabled
  end

  test "owner can configure a scoped key without rendering it", %{conn: conn} do
    owner = operator_fixture()
    tenant = tenant_fixture()
    {:ok, view, html} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")
    assert html =~ "Agent provider connections"
    view |> element("#provider-scope-form") |> render_submit(%{"scope" => "tenant:#{tenant.id}"})

    html =
      view
      |> element("#provider-key-form")
      |> render_submit(%{"provider" => "openai", "credential" => "PRIVATE-NEVER-REDISPLAY"})

    assert html =~ "pending_proof"
    refute html =~ "PRIVATE-NEVER-REDISPLAY"
    assert {:error, :provider_unverified} = Connections.resolve({:tenant, tenant.id}, :openai)
  end

  test "owner revocation after mount blocks submitted credentials", %{conn: conn} do
    owner = operator_fixture()
    tenant = tenant_fixture()
    {:ok, view, _} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")
    view |> element("#provider-scope-form") |> render_submit(%{"scope" => "tenant:#{tenant.id}"})
    Accounts.disable_user(owner)

    html =
      view
      |> element("#provider-key-form")
      |> render_submit(%{"provider" => "openai", "credential" => "PRIVATE"})

    assert html =~ "Provider action unavailable"

    assert Repo.aggregate(
             AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection,
             :count
           ) == 0

    refute html =~ "value=\"PRIVATE\""
  end
end
