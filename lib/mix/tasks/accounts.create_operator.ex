defmodule Mix.Tasks.Accounts.CreateOperator do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Accounts

  @shortdoc "Creates or updates an internal platform operator account"

  @moduledoc """
  Creates or updates an internal platform operator account.

      mix accounts.create_operator --email owner@example.com --password "long-password"

  Environment fallback:

      ADMIN_EMAIL=owner@example.com ADMIN_PASSWORD="long-password" mix accounts.create_operator

  The password is never printed.
  """

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")
    reject_role_configuration!(args)

    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [email: :string, password: :string, status: :string]
      )

    email = option_or_env(opts, :email, "ADMIN_EMAIL")
    password = option_or_env(opts, :password, "ADMIN_PASSWORD")
    status = option_or_env(opts, :status, "ADMIN_STATUS")

    require_value!(email, "--email or ADMIN_EMAIL")
    require_value!(password, "--password or ADMIN_PASSWORD")

    case Accounts.get_user_by_email(email) do
      nil ->
        create_operator(email, password, status || "active")

      operator ->
        update_operator(operator, email, password, status)
    end
  end

  defp create_operator(email, password, status) do
    case Accounts.create_user(%{email: email, password: password, role: "owner", status: status}) do
      {:ok, operator} ->
        Mix.shell().info("Created owner operator #{operator.email}.")

      {:error, changeset} ->
        Mix.raise("Could not create operator: #{inspect(changeset.errors)}")
    end
  end

  defp update_operator(operator, email, password, status) do
    attrs =
      %{email: email, role: "owner"}
      |> maybe_put(:status, status)

    with {:ok, operator} <-
           Accounts.update_user(operator, attrs),
         {:ok, operator} <- Accounts.update_user_password(operator, password) do
      Mix.shell().info("Updated owner operator #{operator.email}.")
    else
      {:error, changeset} ->
        Mix.raise("Could not update operator: #{inspect(changeset.errors)}")
    end
  end

  defp reject_role_configuration!(args) do
    if Enum.any?(args, &(&1 == "--role" or String.starts_with?(&1, "--role="))) or
         present?(System.get_env("ADMIN_ROLE")) do
      Mix.raise("Operator roles are owner-only; remove --role and ADMIN_ROLE.")
    end
  end

  defp option_or_env(opts, key, env_key) do
    Keyword.get(opts, key) || System.get_env(env_key)
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)

  defp require_value!(value, _label) when is_binary(value) and value != "", do: :ok
  defp require_value!(_value, label), do: Mix.raise("Missing #{label}.")

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
