defmodule AgenticAssistantPlatformVe.SeedsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  alias AgenticAssistantPlatformVe.{Seeds, Tenants.Tenant, Providers.Connection}

  test "default seeding is empty and cannot create credential or execution authority" do
    before = {Repo.aggregate(Tenant, :count), Repo.aggregate(Connection, :count)}
    assert Seeds.run() == %{status: :empty}
    assert Seeds.run() == %{status: :empty}
    assert {Repo.aggregate(Tenant, :count), Repo.aggregate(Connection, :count)} == before
  end
end
