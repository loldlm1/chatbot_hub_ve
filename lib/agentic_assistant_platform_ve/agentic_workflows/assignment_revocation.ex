defmodule AgenticAssistantPlatformVe.AgenticWorkflows.AssignmentRevocation do
  @moduledoc """
  Owner-scoped assignment disable/revocation transaction.
  """

  import Ecto.Query

  alias Ecto.Multi
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @tenant_surface "storefront"
  @tenant_role "tenant_ecommerce"
  @organization_surface "organization_catalog"
  @organization_role "organization_catalog"

  def disable_active_assignment(runtime_scope, surface, environment, opts \\ [])

  def disable_active_assignment(%RuntimeScope{} = runtime_scope, surface, environment, opts) do
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))
    metadata = option(opts, :metadata, %{})
    deactivated_at = option(opts, :deactivated_at, DateTime.utc_now(:second))

    multi =
      Multi.new()
      |> Multi.run(:surface, fn _repo, _changes ->
        with :ok <- validate_runtime_surface(runtime_scope, surface) do
          {:ok, surface}
        end
      end)
      |> Multi.run(:assistant, fn _repo, _changes -> verify_runtime_scope(runtime_scope) end)
      |> Multi.run(:owner, fn _repo, _changes -> owner_attrs(runtime_scope) end)
      |> Multi.run(:assignment, fn repo, %{owner: owner_attrs} ->
        assignment =
          owner_attrs
          |> active_assignment_query(
            runtime_scope.assistant_id,
            surface,
            environment,
            rollout_scope
          )
          |> lock("FOR UPDATE")
          |> repo.one()

        case assignment do
          %Assignment{} = assignment -> {:ok, assignment}
          nil -> {:error, :not_found}
        end
      end)
      |> Multi.update(:disabled_assignment, fn %{assignment: assignment} ->
        Assignment.replace_changeset(assignment, %{
          status: "disabled",
          deactivated_at: deactivated_at,
          metadata: assignment_disable_metadata(assignment.metadata, metadata)
        })
      end)

    case Repo.transaction(multi) do
      {:ok, %{disabled_assignment: assignment}} ->
        {:ok, Repo.preload(assignment, [:workflow, :workflow_version, :assistant])}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  def disable_active_assignment(_runtime_scope, _surface, _environment, _opts),
    do: {:error, :invalid_scope}

  defp assignment_disable_metadata(existing_metadata, metadata) do
    existing_metadata = if is_map(existing_metadata), do: existing_metadata, else: %{}
    metadata = if is_map(metadata), do: metadata, else: %{}

    existing_metadata
    |> Map.merge(metadata)
    |> Map.put("assignment_status", "disabled")
    |> Map.put_new("disabled_source", "agentic_workflow_assignment_disable")
  end

  defp verify_runtime_scope(%RuntimeScope{} = runtime_scope) do
    with %Assistant{} = assistant <- Repo.get(Assistant, runtime_scope.assistant_id),
         :ok <- ensure_assistant_matches_runtime_scope(assistant, runtime_scope),
         :ok <- ensure_assistant_active(assistant),
         :ok <- ensure_runtime_owner_active(runtime_scope) do
      {:ok, assistant}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "tenant"} = assistant,
         %RuntimeScope{scope_type: "tenant"} = runtime_scope
       ) do
    if assistant.tenant_id == runtime_scope.tenant_id and
         assistant.role == runtime_scope.role and
         assistant.role == @tenant_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "organization"} = assistant,
         %RuntimeScope{scope_type: "organization"} = runtime_scope
       ) do
    if assistant.organization_id == runtime_scope.organization_id and
         assistant.role == runtime_scope.role and
         assistant.role == @organization_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(_assistant, _runtime_scope),
    do: {:error, :not_found}

  defp ensure_assistant_active(%Assistant{status: "active"}), do: :ok
  defp ensure_assistant_active(%Assistant{}), do: {:error, :assistant_inactive}
  defp ensure_assistant_active(_assistant), do: {:error, :not_found}

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "tenant"} = runtime_scope) do
    case Repo.get(Tenant, runtime_scope.tenant_id) do
      %Tenant{status: "active"} -> :ok
      %Tenant{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "organization"} = runtime_scope) do
    case Repo.get(Organization, runtime_scope.organization_id) do
      %Organization{status: "active"} -> :ok
      %Organization{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(_runtime_scope), do: {:error, :invalid_scope}

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "tenant", role: @tenant_role},
         @tenant_surface
       ),
       do: :ok

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "organization", role: @organization_role},
         @organization_surface
       ),
       do: :ok

  defp validate_runtime_surface(%RuntimeScope{}, _surface), do: {:error, :unsupported_surface}

  defp owner_attrs(%RuntimeScope{scope_type: "tenant"} = scope)
       when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "organization"} = scope)
       when is_integer(scope.organization_id) do
    {:ok,
     %{owner_scope_type: "organization", tenant_id: nil, organization_id: scope.organization_id}}
  end

  defp owner_attrs(_scope), do: {:error, :invalid_scope}

  defp active_assignment_query(owner_attrs, assistant_id, surface, environment, rollout_scope) do
    Assignment
    |> scope_query(owner_attrs)
    |> where(
      [assignment],
      assignment.assistant_id == ^assistant_id and
        assignment.assistant_surface == ^surface and
        assignment.environment == ^environment and
        assignment.rollout_scope == ^rollout_scope and
        assignment.status == "active"
    )
  end

  defp scope_query(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(query, [record], record.owner_scope_type == "tenant" and record.tenant_id == ^tenant_id)
  end

  defp scope_query(query, %{owner_scope_type: "organization", organization_id: organization_id}) do
    where(
      query,
      [record],
      record.owner_scope_type == "organization" and record.organization_id == ^organization_id
    )
  end

  defp option(opts, key, default) when is_list(opts) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp option(%{} = opts, key, default) do
    Map.get(opts, key, Map.get(opts, to_string(key), default))
  end

  defp option(_opts, _key, default), do: default

  defp normalize_string(nil), do: nil
  defp normalize_string(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_string(value) when is_binary(value), do: String.trim(value)
  defp normalize_string(value), do: value
end
