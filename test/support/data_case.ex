defmodule AgenticAssistantPlatformVe.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use AgenticAssistantPlatformVe.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  alias AgenticAssistantPlatformVe.AgenticWorkflowsFixtures
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

  @app :agentic_assistant_platform_ve
  @runtime_config_key :agentic_workflow_runtime_adoption

  using do
    quote do
      alias AgenticAssistantPlatformVe.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      use Oban.Testing, repo: AgenticAssistantPlatformVe.Repo
      import AgenticAssistantPlatformVe.DataCase
      import AgenticAssistantPlatformVe.AccountsFixtures
      import AgenticAssistantPlatformVe.AgenticWorkflowsFixtures
      import AgenticAssistantPlatformVe.ApiKeysFixtures
      import AgenticAssistantPlatformVe.ChatFixtures
      import AgenticAssistantPlatformVe.EcommerceFixtures
      import AgenticAssistantPlatformVe.OrganizationsFixtures
      import AgenticAssistantPlatformVe.TenantsFixtures
      import AgenticAssistantPlatformVe.WidgetFixtures
    end
  end

  setup tags do
    AgenticAssistantPlatformVe.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    pid =
      Ecto.Adapters.SQL.Sandbox.start_owner!(AgenticAssistantPlatformVe.Repo,
        shared: not tags[:async]
      )

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  def enable_assignment_runtime!(scope, opts \\ []) do
    {:ok, runtime_scope} = RuntimeScope.from_tenant_scope(scope)

    workflow =
      AgenticWorkflowsFixtures.workflow_fixture(runtime_scope, key: "planned_tool_answer")

    version =
      AgenticWorkflowsFixtures.runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    environment = Keyword.get(opts, :environment, "staging")
    rollout_scope = Keyword.get(opts, :rollout_scope, "assignment_live")

    AgenticWorkflowsFixtures.assignment_fixture(runtime_scope, version, "storefront",
      environment: environment,
      rollout_scope: rollout_scope
    )

    AgenticWorkflowsFixtures.live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: environment,
      rollout_scope: rollout_scope
    )

    Application.put_env(@app, @runtime_config_key,
      enabled: true,
      strategy: "percentage",
      percentage: 100,
      environment: environment,
      rollout_scope: rollout_scope
    )

    runtime_scope
  end

  def restore_runtime_adoption_config(_context) do
    original = Application.get_env(@app, @runtime_config_key)

    on_exit(fn ->
      if is_nil(original) do
        Application.delete_env(@app, @runtime_config_key)
      else
        Application.put_env(@app, @runtime_config_key, original)
      end
    end)

    :ok
  end
end
