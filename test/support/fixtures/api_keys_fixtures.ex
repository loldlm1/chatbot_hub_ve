defmodule AgenticAssistantPlatformVe.ApiKeysFixtures do
  alias AgenticAssistantPlatformVe.ApiKeys

  def unique_key_name do
    "API key #{System.unique_integer([:positive])}"
  end

  def api_key_fixture(scope, token_type, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{name: unique_key_name()})
    {:ok, result} = ApiKeys.create_key(scope, token_type, attrs)
    result
  end

  def widget_key_fixture(scope, attrs \\ %{}) do
    api_key_fixture(scope, "widget", attrs)
  end

  def integration_key_fixture(scope, attrs \\ %{}) do
    api_key_fixture(scope, "integration", attrs)
  end

  def admin_key_fixture(scope, attrs \\ %{}) do
    api_key_fixture(scope, "admin", attrs)
  end
end
