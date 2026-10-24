defmodule AgenticAssistantPlatformVeWeb.Admin.ProviderConnectionsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections

  test "account choices, supported efforts and drafts survive a completed asynchronous discovery",
       %{conn: conn} do
    {view, c} = catalog_view(conn)
    assert has_element?(view, "#provider-select-#{c.id} select[name=model] option[value=exact]")
    assert has_element?(view, "#provider-select-#{c.id} select[name=reasoning] option[value=max]")

    refute has_element?(
             view,
             "#provider-select-#{c.id} select[name=reasoning] option[value=ultra]"
           )

    view
    |> element("#provider-select-#{c.id}")
    |> render_change(%{
      "connection_id" => to_string(c.id),
      "profile" => "admin",
      "model" => "exact",
      "reasoning" => "max"
    })

    render_click(view, "provider:discover", %{"id" => to_string(c.id)})
    watch = :sys.get_state(view.pid).socket.private.provider_poll
    assert is_reference(watch.timer)
    job = Repo.one!(Oban.Job)
    Repo.update!(Ecto.Changeset.change(job, state: "completed"))
    before = Repo.aggregate(Oban.Job, :count)
    send(view.pid, {:provider_poll, watch.generation})
    html = render(view)
    assert html =~ "Discovery completed"

    assert has_element?(
             view,
             "#provider-select-#{c.id} select[name=profile] option[value=admin][selected]"
           )

    assert has_element?(
             view,
             "#provider-select-#{c.id} select[name=reasoning] option[value=max][selected]"
           )

    assert Repo.aggregate(Oban.Job, :count) == before
    assert :sys.get_state(view.pid).socket.private[:provider_poll] == nil
    refute html =~ "PRIVATE"
  end

  test "replacement scope ignores stale ticks and a current tick rechecks owner authority", %{
    conn: conn
  } do
    {view, c} = catalog_view(conn)
    render_click(view, "provider:discover", %{"id" => to_string(c.id)})
    previous = :sys.get_state(view.pid).socket.private.provider_poll
    other = tenant_fixture()
    view |> element("#provider-scope-form") |> render_submit(%{"scope" => "tenant:#{other.id}"})
    send(view.pid, {:provider_poll, previous.generation})
    render(view)
    refute has_element?(view, "#provider-connection-#{c.id}")
    assert Process.read_timer(previous.timer) == false

    view
    |> element("#provider-scope-form")
    |> render_submit(%{"scope" => "tenant:#{c.tenant_id}"})

    current = :sys.get_state(view.pid).socket.private.provider_poll
    owner = :sys.get_state(view.pid).socket.assigns.current_operator
    Accounts.disable_user(owner)
    send(view.pid, {:provider_poll, current.generation})
    assert_redirect(view, ~p"/admin/login")
  end

  test "automatic updates have a deadline and manual refresh can resume them", %{conn: conn} do
    {view, c} = catalog_view(conn)
    render_click(view, "provider:discover", %{"id" => to_string(c.id)})
    watch = :sys.get_state(view.pid).socket.private.provider_poll

    :sys.replace_state(view.pid, fn state ->
      put_in(
        state.socket.private[:provider_poll].deadline,
        System.monotonic_time(:millisecond) - 1
      )
    end)

    send(view.pid, {:provider_poll, watch.generation})
    assert render(view) =~ "Automatic updates paused"
    assert :sys.get_state(view.pid).socket.private[:provider_poll] == nil
    render_click(view, "provider:reload")
    resumed = :sys.get_state(view.pid).socket.private.provider_poll
    assert is_reference(resumed.timer)
    render_click(view, "provider:reload")
    replacement = :sys.get_state(view.pid).socket.private.provider_poll
    assert Process.read_timer(resumed.timer) == false
    refute replacement.generation == resumed.generation
    send(view.pid, {:provider_poll, resumed.generation})
    render(view)

    assert :sys.get_state(view.pid).socket.private.provider_poll.generation ==
             replacement.generation
  end

  test "completed exact proof updates this view and stops polling", %{conn: conn} do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    {view, c} = catalog_view(conn)

    view
    |> element("#provider-select-#{c.id}")
    |> render_submit(%{
      "connection_id" => to_string(c.id),
      "profile" => "admin",
      "model" => "exact",
      "reasoning" => "low"
    })

    view |> element("#provider-prove-#{c.id}-admin") |> render_click()
    watch = :sys.get_state(view.pid).socket.private.provider_poll
    assert render(view) =~ "Verification queued"
    current = Repo.reload!(c)

    proof = %{
      "completed" => true,
      "auth_version" => current.auth_version,
      "selection_digest" =>
        Base.encode16(
          AgenticAssistantPlatformVe.AgentRuntime.Inference.ProfileProof.digest(
            current.selections["admin"]
          ),
          case: :lower
        )
    }

    Repo.update!(Ecto.Changeset.change(current, proofs: %{"admin" => proof}, status: "ready"))
    run = Repo.one!(AgenticAssistantPlatformVe.AgentRuntime.Run)
    Repo.update!(Ecto.Changeset.change(run, status: "completed"))
    send(view.pid, {:provider_poll, watch.generation})
    assert render(view) =~ "Verified for this credential version"
    assert :sys.get_state(view.pid).socket.private[:provider_poll] == nil
  end

  test "fresh profile controls retain the saved non-first reasoning effort", %{conn: conn} do
    {view, c} = catalog_view(conn)
    owner = :sys.get_state(view.pid).socket.assigns.current_operator
    selection = %{"model" => "exact", "reasoning" => "max", "context_window" => 32000}
    Repo.update!(Ecto.Changeset.change(c, selections: %{"storefront" => selection}))
    {:ok, fresh, _} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")

    fresh
    |> element("#provider-scope-form")
    |> render_submit(%{"scope" => "tenant:#{c.tenant_id}"})

    assert has_element?(
             fresh,
             "#provider-select-#{c.id} select[name=reasoning] option[value=max][selected]"
           )
  end

  test "owner renews OAuth asynchronously and must explicitly verify the new version", %{
    conn: conn
  } do
    {view, c} = catalog_view(conn)
    c = Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection, c.id)

    c =
      Repo.update!(
        Ecto.Changeset.change(c,
          auth_mode: "oauth",
          expires_at: DateTime.add(DateTime.utc_now(:second), -1)
        )
      )

    render_click(view, "provider:reload")
    assert render(view) =~ "OpenAI session expired"
    view |> element("#provider-refresh-#{c.id}") |> render_click()
    assert render(view) =~ "Session refresh queued"
    watch = :sys.get_state(view.pid).socket.private.provider_poll
    job = Repo.one!(Oban.Job)
    assert job.args["version"] == c.auth_version
    refute inspect(job.args) =~ "PRIVATE"

    c =
      Repo.update!(
        Ecto.Changeset.change(c,
          auth_version: c.auth_version + 1,
          status: "pending_proof",
          proofs: %{},
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        )
      )

    Repo.update!(
      Ecto.Changeset.change(job,
        state: "completed",
        meta: %{"completed_version" => c.auth_version}
      )
    )

    send(view.pid, {:provider_poll, watch.generation})
    assert render(view) =~ "Session refreshed. Verify each selected profile again."
    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentRuntime.Run, :count) == 0
    assert :sys.get_state(view.pid).socket.private.provider_poll.kind == :expiry

    render_click(view, "provider:refresh", %{
      "id" => to_string(c.id),
      "version" => to_string(c.auth_version - 1)
    })

    assert Repo.aggregate(Oban.Job, :count) == 1
  end

  test "idle OAuth readiness expires automatically with one cancellable timer", %{conn: conn} do
    {view, c} = catalog_view(conn)
    c = Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection, c.id)

    c =
      Repo.update!(
        Ecto.Changeset.change(c,
          auth_mode: "oauth",
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        )
      )

    render_click(view, "provider:reload")
    watch = :sys.get_state(view.pid).socket.private.provider_poll
    assert watch.kind == :expiry

    Repo.update!(
      Ecto.Changeset.change(c, expires_at: DateTime.add(DateTime.utc_now(:second), -1))
    )

    send(view.pid, {:provider_poll, watch.generation})
    assert render(view) =~ "OpenAI session expired"
    assert :sys.get_state(view.pid).socket.private.provider_poll == nil
    assert Process.read_timer(watch.timer) == false
  end

  @tag :expiry_edge
  test "a usable snapshot that expires before timer scheduling gets an immediate recheck" do
    alias AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI
    now = DateTime.utc_now()

    row = %{
      auth_mode: "oauth",
      expires_at: DateTime.add(now, -1),
      activity: %{availability: :ready}
    }

    assert ProviderConnectionsUI.expiry_delay([row], now) == 0

    assert ProviderConnectionsUI.expiry_delay([put_in(row.activity.availability, :expired)], now) ==
             nil
  end

  defp catalog_view(conn) do
    owner = operator_fixture()
    tenant = tenant_fixture()
    {:ok, view, _} = conn |> log_in_operator(owner) |> live(~p"/admin/runtime/models")
    view |> element("#provider-scope-form") |> render_submit(%{"scope" => "tenant:#{tenant.id}"})

    view
    |> element("#provider-key-form")
    |> render_submit(%{"provider" => "openai", "credential" => "PRIVATE-CATALOG-UI"})

    c = Repo.one!(AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderConnection)

    model = %{
      "slug" => "exact",
      "display_name" => "Account model",
      "supports_tools" => true,
      "reasoning_efforts" => ["low", "max"],
      "context_window" => 32000,
      "visibility" => "list"
    }

    c = c |> Ecto.Changeset.change(catalog: %{"models" => [model]}) |> Repo.update!()
    render_click(view, "provider:reload")
    {view, c}
  end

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

    render_click(view, "provider:prove", %{
      "id" => to_string(connection.id),
      "profile" => "storefront"
    })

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
