defmodule AgenticAssistantPlatformVe.LLM.RetryPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.RetryPolicy

  test "retries only bounded transient errors" do
    assert RetryPolicy.retry?(Error.timeout(), 1, 2)
    assert RetryPolicy.retry?(Error.rate_limited(), 1, 2)
    assert RetryPolicy.retry?(Error.temporary_unavailable(), 1, 2)
    refute RetryPolicy.retry?(Error.timeout(), 2, 2)
    refute RetryPolicy.retry?(Error.invalid_request(), 1, 2)
    refute RetryPolicy.retry?(Error.configuration_error(), 1, 2)
  end

  test "normalizes max attempts conservatively" do
    assert RetryPolicy.max_attempts(max_attempts: 0) == 1
    assert RetryPolicy.max_attempts(max_attempts: 2) == 2
    assert RetryPolicy.max_attempts(max_attempts: 20) == 3
  end
end
