defmodule Mix.Tasks.Accounts.CreateOperator do
  use Mix.Task

  alias ChatbotHubVe.Accounts

  @shortdoc "Creates or updates an internal hub operator account"

  @moduledoc """
  Creates or updates an internal hub operator account.

      mix accounts.create_operator --email owner@example.com --password "long-password" --role owner

  Environment fallback:

      ADMIN_EMAIL=owner@example.com ADMIN_PASSWORD="long-password" mix accounts.create_operator

  The password is never printed.
  """

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [email: :string, password: :string, role: :string, status: :string]
      )

    email = option_or_env(opts, :email, "ADMIN_EMAIL")
    password = option_or_env(opts, :password, "ADMIN_PASSWORD")
    role = option_or_env(opts, :role, "ADMIN_ROLE")
    status = option_or_env(opts, :status, "ADMIN_STATUS")

    require_value!(email, "--email or ADMIN_EMAIL")
    require_value!(password, "--password or ADMIN_PASSWORD")

    case Accounts.get_user_by_email(email) do
      nil ->
        create_operator(email, password, role || default_role(), status || "active")

      operator ->
        update_operator(operator, email, password, role, status)
    end
  end

  defp create_operator(email, password, role, status) do
    case Accounts.create_user(%{email: email, password: password, role: role, status: status}) do
      {:ok, operator} ->
        Mix.shell().info("Created #{operator.role} operator #{operator.email}.")

      {:error, changeset} ->
        Mix.raise("Could not create operator: #{inspect(changeset.errors)}")
    end
  end

  defp update_operator(operator, email, password, role, status) do
    attrs =
      %{email: email}
      |> maybe_put(:role, role)
      |> maybe_put(:status, status)

    with {:ok, operator} <-
           Accounts.update_user(operator, attrs),
         {:ok, operator} <- Accounts.update_user_password(operator, password) do
      Mix.shell().info("Updated #{operator.role} operator #{operator.email}.")
    else
      {:error, changeset} ->
        Mix.raise("Could not update operator: #{inspect(changeset.errors)}")
    end
  end

  defp default_role do
    if Accounts.count_owners() == 0, do: "owner", else: "admin"
  end

  defp option_or_env(opts, key, env_key) do
    Keyword.get(opts, key) || System.get_env(env_key)
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)

  defp require_value!(value, _label) when is_binary(value) and value != "", do: :ok
  defp require_value!(_value, label), do: Mix.raise("Missing #{label}.")
end
