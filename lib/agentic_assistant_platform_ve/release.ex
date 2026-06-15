defmodule AgenticAssistantPlatformVe.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Seeds

  @app :agentic_assistant_platform_ve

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

  def seed do
    load_app()

    Seeds.run!()
    |> Seeds.print_summary()
  end

  def bootstrap do
    require_operator_env!()
    migrate()
    seed()
    create_operator_from_env()
  end

  def reset do
    load_app()
    require_operator_env!()

    for repo <- repos() do
      reset_repo(repo)
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    seed()
    create_operator_from_env()
  end

  def create_operator_from_env do
    {:ok, _started} = Application.ensure_all_started(@app)

    %{email: email, password: password, status: status} = require_operator_env!()

    case Accounts.get_user_by_email(email) do
      nil ->
        create_operator(email, password, status || "active")

      operator ->
        update_operator(operator, email, password, status)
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

  defp reset_repo(repo) do
    adapter = repo.__adapter__()
    config = repo.config()

    case adapter.storage_down(config) do
      :ok -> IO.puts("Dropped database for #{inspect(repo)}.")
      {:error, :already_down} -> IO.puts("Database for #{inspect(repo)} is already down.")
      {:error, term} -> raise "Could not drop database for #{inspect(repo)}: #{inspect(term)}"
    end

    case adapter.storage_up(config) do
      :ok -> IO.puts("Created database for #{inspect(repo)}.")
      {:error, :already_up} -> IO.puts("Database for #{inspect(repo)} is already up.")
      {:error, term} -> raise "Could not create database for #{inspect(repo)}: #{inspect(term)}"
    end
  end

  defp create_operator(email, password, status) do
    case Accounts.create_user(%{email: email, password: password, role: "owner", status: status}) do
      {:ok, operator} ->
        IO.puts("Created owner operator #{operator.email}.")

      {:error, changeset} ->
        raise "Could not create operator: #{inspect(changeset.errors)}"
    end
  end

  defp update_operator(operator, email, password, status) do
    attrs =
      %{email: email, role: "owner"}
      |> maybe_put(:status, status)

    with {:ok, operator} <- Accounts.update_user(operator, attrs),
         {:ok, operator} <- Accounts.update_user_password(operator, password) do
      IO.puts("Updated owner operator #{operator.email}.")
    else
      {:error, changeset} ->
        raise "Could not update operator: #{inspect(changeset.errors)}"
    end
  end

  defp reject_role_configuration! do
    if present?(System.get_env("ADMIN_ROLE")) do
      raise "Operator roles are owner-only; remove ADMIN_ROLE."
    end
  end

  defp require_operator_env! do
    email = System.get_env("ADMIN_EMAIL")
    password = System.get_env("ADMIN_PASSWORD")
    status = System.get_env("ADMIN_STATUS")

    require_env!(email, "ADMIN_EMAIL")
    require_env!(password, "ADMIN_PASSWORD")
    reject_role_configuration!()

    %{email: email, password: password, status: status}
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)

  defp require_env!(value, _name) when is_binary(value) and value != "", do: :ok
  defp require_env!(_value, name), do: raise("Missing #{name}.")

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
