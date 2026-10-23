defmodule AgenticAssistantPlatformVeWeb.Admin.ProviderConnectionsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections

  test "owner can enqueue an exact profile proof without exposing its authority", %{conn: conn} do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    owner = operator_fixture()
    tenant = tenant_fixture()
    {:ok, view, _} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")
    view |> element("#provider-scope-form") |> render_submit(%{"scope" => "tenant:#{tenant.id}"})

    view
    |> element("#provider-key-form")
    |> render_submit(%{"provider" => "openai", "credential" => "PRIVATE-PROOF-UI"})

    connection = Repo.one!(AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection)

    connection
    |> Ecto.Changeset.change(
      selections: %{
        "storefront" => %{"model" => "exact", "reasoning" => "low", "context_window" => 16_384}
      }
    )
    |> Repo.update!()

    render_click(view, "provider:reload")
    html = view |> element("#provider-prove-#{connection.id}-storefront") |> render_click()
    assert html =~ "Inference verification queued"
    refute html =~ "PRIVATE-PROOF-UI"
    run = Repo.one!(AgenticAssistantPlatformVe.AgentRuntime.Run)
    assert run.purpose == "proof"
    assert run.tenant_id == tenant.id
    Accounts.disable_user(owner)
    view |> element("#provider-prove-#{connection.id}-storefront") |> render_click()
    assert_redirect(view, ~p"/admin/login")
    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentRuntime.Run, :count) == 1
  end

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
    view |> element("#fallback-toggle") |> render_click()
    assert_redirect(view, ~p"/admin/login")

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

    view
    |> element("#provider-key-form")
    |> render_submit(%{"provider" => "openai", "credential" => "PRIVATE"})

    assert_redirect(view, ~p"/admin/login")

    assert Repo.aggregate(
             AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection,
             :count
           ) == 0
  end
end
