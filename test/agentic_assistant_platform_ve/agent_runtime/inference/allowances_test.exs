defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.AllowancesTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import AgenticAssistantPlatformVe.AccountsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Allowances, Connections}

  setup do
    token = Accounts.generate_user_session_token(operator_fixture())
    {:ok, ref} = Connections.owner_session(token)
    scope = {:tenant, scope_fixture().tenant_id}
    %{ref: ref, token: token, scope: scope}
  end

  test "owner-only default-off entitlement has a fixed monthly ceiling", f do
    assert {:ok, %{enabled: false, limit_micros: 10_000_000}} = Allowances.status(f.ref, f.scope)
    assert {:error, :unauthorized} = Allowances.configure(nil, f.scope, true)
    assert {:ok, %{enabled: true}} = Allowances.configure(f.ref, f.scope, true)
    assert {:ok, %{enabled: false}} = Allowances.configure(f.ref, f.scope, false)
    Accounts.delete_user_session_token(f.token)
    assert {:error, :unauthorized} = Allowances.configure(f.ref, f.scope, true)
  end

  test "organization entitlement cannot draw tenant funds", f do
    organization = AgenticAssistantPlatformVe.OrganizationsFixtures.organization_fixture()

    assert {:error, :fallback_unavailable} =
             Allowances.configure(f.ref, {:organization, organization.id}, true)
  end
end
