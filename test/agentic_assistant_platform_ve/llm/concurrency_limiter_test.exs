defmodule AgenticAssistantPlatformVe.LLM.ConcurrencyLimiterTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.ConcurrencyLimiter
  alias AgenticAssistantPlatformVe.LLM.Error

  test "enforces per-tenant and global limits and releases permits" do
    scope = scope_fixture()
    name = :"limiter_#{System.unique_integer([:positive])}"
    start_supervised!({ConcurrencyLimiter, name: name})

    assert {:ok, ref} = ConcurrencyLimiter.acquire(scope, name: name, global_limit: 1)

    assert {:error, %Error{type: :capacity_limited}} =
             ConcurrencyLimiter.acquire(scope, name: name, global_limit: 1)

    ConcurrencyLimiter.release(ref, name: name)
    assert {:ok, ref2} = ConcurrencyLimiter.acquire(scope, name: name, global_limit: 1)
    ConcurrencyLimiter.release(ref2, name: name)
  end

  test "with_permit releases after the function returns" do
    scope = scope_fixture()
    name = :"limiter_#{System.unique_integer([:positive])}"
    start_supervised!({ConcurrencyLimiter, name: name})

    assert :ok =
             ConcurrencyLimiter.with_permit(scope, [name: name, per_tenant_limit: 1], fn ->
               :ok
             end)

    assert {:ok, ref} = ConcurrencyLimiter.acquire(scope, name: name, per_tenant_limit: 1)
    ConcurrencyLimiter.release(ref, name: name)
  end
end
