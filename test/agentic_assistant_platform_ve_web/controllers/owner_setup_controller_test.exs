defmodule AgenticAssistantPlatformVeWeb.OwnerSetupControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import AgenticAssistantPlatformVeWeb.OwnerConnHelpers
  alias AgenticAssistantPlatformVe.{Repo, Tenants}

  setup do
    owner = operator_fixture()
    tenant = tenant_fixture(%{name: "Synthetic setup"})
    %{conn: owner_login(owner), tenant: tenant, base: "/owner/stores/#{tenant.public_id}"}
  end

  test "setup is scoped, escaped and does not dispatch background work", ctx do
    before = Repo.aggregate(Oban.Job, :count)
    conn = owner_page(ctx.conn, ctx.base <> "/setup")
    body = html_response(conn, 200)
    assert body =~ "Store details"
    assert body =~ "Store expertise"
    assert body =~ "Allowed origins"
    assert body =~ "API keys"
    assert body =~ "Private setup"
    assert Repo.aggregate(Oban.Job, :count) == before
    assert Tenants.get_assistant_profile(Tenants.scope_for_tenant(ctx.tenant)) == nil
  end

  test "metadata save redirects and unsafe fields are rejected", ctx do
    conn = owner_form(ctx.conn, ctx.base <> "/setup/metadata", %{"name" => "<b>New name</b>"})
    assert redirected_to(conn) == ctx.base <> "/setup"
    page = owner_page(conn, ctx.base <> "/setup")
    assert html_response(page, 200) =~ "&lt;b&gt;New name&lt;/b&gt;"

    denied =
      owner_form(page, ctx.base <> "/setup/metadata", %{
        "name" => "Change",
        "status" => "disabled"
      })

    assert denied.status == 400
    assert Tenants.get_tenant(ctx.tenant.id).status == "active"
  end

  test "validation retains only safe input with associated feedback", ctx do
    page = owner_page(ctx.conn, ctx.base <> "/setup")

    conn =
      owner_form(page, ctx.base <> "/setup/profile", %{
        "store_domain" => String.duplicate("x", 121)
      })

    body = html_response(conn, 422)
    assert body =~ String.duplicate("x", 121)
    assert body =~ "role=\"alert\""
    assert body =~ "data-owner-error"
  end

  test "new store accepts only display metadata", ctx do
    conn = owner_form(ctx.conn, "/owner/stores", %{"name" => "New synthetic store"})
    assert redirected_to(conn) =~ ~r|/owner/stores/ten_[A-Za-z0-9_-]+/setup$|

    denied =
      owner_form(ctx.conn, "/owner/stores", %{
        "name" => "Another store",
        "settings" => %{"private" => "value"}
      })

    assert denied.status == 400
  end
end
