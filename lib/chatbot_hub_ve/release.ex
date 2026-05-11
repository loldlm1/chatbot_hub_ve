defmodule ChatbotHubVe.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  alias ChatbotHubVe.Accounts

  @app :chatbot_hub_ve

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  def create_operator_from_env do
    {:ok, _started} = Application.ensure_all_started(@app)

    email = System.get_env("ADMIN_EMAIL")
    password = System.get_env("ADMIN_PASSWORD")
    role = System.get_env("ADMIN_ROLE")
    status = System.get_env("ADMIN_STATUS")

    require_env!(email, "ADMIN_EMAIL")
    require_env!(password, "ADMIN_PASSWORD")

    case Accounts.get_user_by_email(email) do
      nil ->
        create_operator(email, password, role || default_role(), status || "active")

      operator ->
        update_operator(operator, email, password, role, status)
    end
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end

  defp create_operator(email, password, role, status) do
    case Accounts.create_user(%{email: email, password: password, role: role, status: status}) do
      {:ok, operator} ->
        IO.puts("Created #{operator.role} operator #{operator.email}.")

      {:error, changeset} ->
        raise "Could not create operator: #{inspect(changeset.errors)}"
    end
  end

  defp update_operator(operator, email, password, role, status) do
    attrs =
      %{email: email}
      |> maybe_put(:role, role)
      |> maybe_put(:status, status)

    with {:ok, operator} <- Accounts.update_user(operator, attrs),
         {:ok, operator} <- Accounts.update_user_password(operator, password) do
      IO.puts("Updated #{operator.role} operator #{operator.email}.")
    else
      {:error, changeset} ->
        raise "Could not update operator: #{inspect(changeset.errors)}"
    end
  end

  defp default_role do
    if Accounts.count_owners() == 0, do: "owner", else: "admin"
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)

  defp require_env!(value, _name) when is_binary(value) and value != "", do: :ok
  defp require_env!(_value, name), do: raise("Missing #{name}.")
end
