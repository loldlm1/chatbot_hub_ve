defmodule AgenticAssistantPlatformVe.Assistants do
  import Ecto.Query

  alias Ecto.Multi
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScopeTenant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @public_id_collision_attempts 3
  @tenant_role "tenant_ecommerce"
  @organization_role "organization_catalog"
  @default_tenant_scope_name "Default tenant catalog scope"
  @default_organization_scope_name "Default organization catalog scope"

  def list_assistants(opts \\ []) do
    Assistant
    |> filter_assistants(opts)
    |> order_by([assistant], asc: assistant.name)
    |> Repo.all()
  end

  def get_assistant!(id), do: Repo.get!(Assistant, id)
  def get_assistant(id), do: Repo.get(Assistant, id)

  def get_assistant_by_public_id(public_id) when is_binary(public_id) do
    Repo.get_by(Assistant, public_id: public_id)
  end

  def get_assistant_by_public_id(_public_id), do: nil

  def create_assistant(attrs \\ %{}) do
    do_create_assistant(attrs, @public_id_collision_attempts)
  end

  def change_assistant(%Assistant{} = assistant, attrs \\ %{}) do
    Assistant.update_changeset(assistant, attrs)
  end

  def update_assistant(%Assistant{} = assistant, attrs) do
    assistant
    |> Assistant.update_changeset(attrs)
    |> Repo.update()
  end

  def disable_assistant(%Assistant{} = assistant) do
    update_assistant(assistant, %{status: "disabled"})
  end

  def get_expertise_profile(%Assistant{} = assistant) do
    Repo.get_by(ExpertiseProfile, assistant_id: assistant.id)
  end

  def get_or_create_expertise_profile(%Assistant{} = assistant) do
    case get_expertise_profile(assistant) do
      %ExpertiseProfile{} = profile ->
        {:ok, profile}

      nil ->
        %ExpertiseProfile{assistant_id: assistant.id}
        |> ExpertiseProfile.changeset(%{})
        |> Repo.insert()
        |> case do
          {:ok, profile} ->
            {:ok, profile}

          {:error, changeset} = error ->
            if Keyword.has_key?(changeset.errors, :assistant_id) do
              case get_expertise_profile(assistant) do
                %ExpertiseProfile{} = profile -> {:ok, profile}
                nil -> error
              end
            else
              error
            end
        end
    end
  end

  def update_expertise_profile(%Assistant{} = assistant, %ExpertiseProfile{} = profile, attrs) do
    with :ok <- ensure_profile_assistant(assistant, profile) do
      profile
      |> ExpertiseProfile.changeset(attrs)
      |> Repo.update()
    end
  end

  def ensure_default_tenant_assistant(%Scope{} = scope) do
    Tenant
    |> Repo.get!(scope.tenant_id)
    |> ensure_default_tenant_assistant()
  end

  def ensure_default_tenant_assistant(%Tenant{} = tenant) do
    case get_owner_assistant(:tenant, tenant.id, @tenant_role) do
      %Assistant{} = assistant -> ensure_default_tenant_scope(assistant, tenant)
      nil -> create_default_tenant_assistant(tenant)
    end
  end

  def ensure_default_organization_assistant(%Organization{} = organization) do
    case get_owner_assistant(:organization, organization.id, @organization_role) do
      %Assistant{} = assistant -> ensure_default_organization_scope(assistant, organization)
      nil -> create_default_organization_assistant(organization)
    end
  end

  def get_active_tenant_assistant(%Scope{} = scope) do
    get_owner_assistant(:tenant, scope.tenant_id, @tenant_role, status: "active")
  end

  def get_active_organization_assistant(%Organization{} = organization) do
    get_owner_assistant(:organization, organization.id, @organization_role, status: "active")
  end

  def list_knowledge_scopes(%Assistant{} = assistant, opts \\ []) do
    KnowledgeScope
    |> where([scope], scope.assistant_id == ^assistant.id)
    |> filter_knowledge_scopes(opts)
    |> order_by([scope], asc: scope.name)
    |> Repo.all()
  end

  def get_default_knowledge_scope(%Assistant{} = assistant) do
    assistant = Repo.preload(assistant, :default_knowledge_scope)
    assistant.default_knowledge_scope
  end

  def active_knowledge_scope_tenant_ids(%Assistant{} = assistant) do
    with {:assistant, true} <- {:assistant, assistant.status == "active"},
         %KnowledgeScope{} = scope <- get_default_knowledge_scope(assistant),
         {:scope, true} <- {:scope, scope.status == "active"},
         :ok <- ensure_scope_owner_active(assistant) do
      {:ok, active_scope_tenant_ids(scope, assistant)}
    else
      {:assistant, false} -> {:error, :assistant_inactive}
      nil -> {:error, :knowledge_scope_not_found}
      {:scope, false} -> {:error, :knowledge_scope_inactive}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_scope_tenants(%KnowledgeScope{} = scope, opts \\ []) do
    KnowledgeScopeTenant
    |> where([scope_tenant], scope_tenant.knowledge_scope_id == ^scope.id)
    |> filter_scope_tenants(opts)
    |> order_by([scope_tenant], asc: scope_tenant.priority, asc: scope_tenant.id)
    |> preload(:tenant)
    |> Repo.all()
  end

  def list_knowledge_scope_tenant_ids(%KnowledgeScope{} = scope, opts \\ []) do
    scope
    |> list_scope_tenants(opts)
    |> Enum.map(& &1.tenant_id)
  end

  defp active_scope_tenant_ids(
         %KnowledgeScope{} = scope,
         %Assistant{scope_type: "organization", organization_id: organization_id}
       ) do
    KnowledgeScopeTenant
    |> join(:inner, [scope_tenant], tenant in Tenant, on: tenant.id == scope_tenant.tenant_id)
    |> join(:inner, [scope_tenant, tenant], membership in OrganizationTenant,
      on: membership.tenant_id == tenant.id
    )
    |> where([scope_tenant, tenant, membership], scope_tenant.knowledge_scope_id == ^scope.id)
    |> where([scope_tenant, tenant, membership], scope_tenant.status == "active")
    |> where([scope_tenant, tenant, membership], tenant.status == "active")
    |> where(
      [scope_tenant, tenant, membership],
      membership.organization_id == ^organization_id and membership.status == "active"
    )
    |> order_by([scope_tenant, tenant, membership],
      asc: scope_tenant.priority,
      asc: scope_tenant.id
    )
    |> select([scope_tenant, _tenant, _membership], scope_tenant.tenant_id)
    |> Repo.all()
  end

  defp active_scope_tenant_ids(%KnowledgeScope{} = scope, _assistant) do
    list_knowledge_scope_tenant_ids(scope, status: "active")
  end

  def add_scope_tenant(scope, tenant_or_id, attrs \\ %{})

  def add_scope_tenant(%KnowledgeScope{} = scope, %Tenant{} = tenant, attrs) do
    add_scope_tenant(scope, tenant.id, attrs)
  end

  def add_scope_tenant(%KnowledgeScope{} = scope, tenant_id, attrs)
      when is_integer(tenant_id) do
    with %KnowledgeScope{} = scope <- Repo.preload(scope, :assistant),
         :ok <- validate_scope_tenant_allowed(scope, tenant_id) do
      attrs =
        attrs
        |> scope_tenant_attrs()
        |> Map.put(:knowledge_scope_id, scope.id)
        |> Map.put(:tenant_id, tenant_id)
        |> Map.put(:status, "active")

      case get_scope_tenant(scope, tenant_id) do
        %KnowledgeScopeTenant{} = scope_tenant ->
          scope_tenant
          |> KnowledgeScopeTenant.update_changeset(attrs)
          |> Repo.update()

        nil ->
          %KnowledgeScopeTenant{}
          |> KnowledgeScopeTenant.changeset(attrs)
          |> Repo.insert()
      end
    end
  end

  def add_scope_tenant(%KnowledgeScope{}, _tenant_id, _attrs), do: {:error, :invalid_tenant}

  def remove_scope_tenant(%KnowledgeScope{} = scope, tenant_id) when is_integer(tenant_id) do
    case get_scope_tenant(scope, tenant_id) do
      %KnowledgeScopeTenant{} = scope_tenant ->
        scope_tenant
        |> KnowledgeScopeTenant.update_changeset(%{status: "disabled"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def remove_scope_tenant(%KnowledgeScope{}, _tenant_id), do: {:error, :not_found}

  defp create_default_tenant_assistant(%Tenant{} = tenant) do
    multi =
      Multi.new()
      |> Multi.run(:assistant, fn _repo, _changes ->
        create_assistant(%{
          scope_type: "tenant",
          tenant_id: tenant.id,
          role: @tenant_role,
          name: "Tenant e-commerce assistant",
          status: "active",
          settings: %{},
          metadata: %{}
        })
      end)
      |> Multi.run(:scope, fn _repo, %{assistant: assistant} ->
        create_knowledge_scope(assistant, %{
          name: @default_tenant_scope_name,
          status: "active",
          visibility: "private",
          settings: %{},
          metadata: %{}
        })
      end)
      |> Multi.run(:default_scope, fn _repo, %{assistant: assistant, scope: scope} ->
        update_assistant(assistant, %{default_knowledge_scope_id: scope.id})
      end)
      |> Multi.run(:scope_tenant, fn _repo, %{scope: scope} ->
        add_scope_tenant(scope, tenant.id)
      end)

    case Repo.transaction(multi) do
      {:ok, %{default_scope: assistant}} ->
        {:ok, Repo.preload(assistant, :default_knowledge_scope, force: true)}

      {:error, :assistant, %Ecto.Changeset{} = changeset, _changes}
      when is_list(changeset.errors) ->
        if unique_owner_conflict?(changeset) do
          ensure_default_tenant_assistant(tenant)
        else
          {:error, changeset}
        end

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp create_default_organization_assistant(%Organization{} = organization) do
    multi =
      Multi.new()
      |> Multi.run(:assistant, fn _repo, _changes ->
        create_assistant(%{
          scope_type: "organization",
          organization_id: organization.id,
          role: @organization_role,
          name: "Organization catalog assistant",
          status: "active",
          settings: %{},
          metadata: %{}
        })
      end)
      |> Multi.run(:scope, fn _repo, %{assistant: assistant} ->
        create_knowledge_scope(assistant, %{
          organization_id: organization.id,
          name: @default_organization_scope_name,
          status: "active",
          visibility: "private",
          settings: %{},
          metadata: %{}
        })
      end)
      |> Multi.run(:default_scope, fn _repo, %{assistant: assistant, scope: scope} ->
        update_assistant(assistant, %{default_knowledge_scope_id: scope.id})
      end)

    case Repo.transaction(multi) do
      {:ok, %{default_scope: assistant}} ->
        {:ok, Repo.preload(assistant, :default_knowledge_scope, force: true)}

      {:error, :assistant, %Ecto.Changeset{} = changeset, _changes}
      when is_list(changeset.errors) ->
        if unique_owner_conflict?(changeset) do
          ensure_default_organization_assistant(organization)
        else
          {:error, changeset}
        end

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp ensure_default_tenant_scope(%Assistant{} = assistant, %Tenant{} = tenant) do
    with {:ok, assistant} <- ensure_default_scope(assistant, @default_tenant_scope_name, %{}),
         %KnowledgeScope{} = scope <- get_default_knowledge_scope(assistant),
         {:ok, _scope_tenant} <- add_scope_tenant(scope, tenant.id) do
      {:ok, Repo.preload(assistant, :default_knowledge_scope, force: true)}
    end
  end

  defp ensure_default_organization_scope(%Assistant{} = assistant, %Organization{} = organization) do
    ensure_default_scope(assistant, @default_organization_scope_name, %{
      organization_id: organization.id
    })
  end

  defp ensure_default_scope(%Assistant{default_knowledge_scope_id: nil} = assistant, name, attrs) do
    case create_knowledge_scope(assistant, Map.put(attrs, :name, name)) do
      {:ok, scope} ->
        assistant
        |> update_assistant(%{default_knowledge_scope_id: scope.id})
        |> case do
          {:ok, assistant} -> {:ok, Repo.preload(assistant, :default_knowledge_scope)}
          error -> error
        end

      {:error, changeset} = error ->
        if Keyword.has_key?(changeset.errors, :assistant_id) do
          case assistant |> list_knowledge_scopes() |> Enum.find(&(&1.name == name)) do
            %KnowledgeScope{} = scope ->
              update_assistant(assistant, %{default_knowledge_scope_id: scope.id})

            nil ->
              error
          end
        else
          error
        end
    end
  end

  defp ensure_default_scope(%Assistant{} = assistant, _name, _attrs) do
    {:ok, Repo.preload(assistant, :default_knowledge_scope, force: true)}
  end

  defp create_knowledge_scope(%Assistant{} = assistant, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> Map.put_new(:assistant_id, assistant.id)
      |> Map.put_new(:status, "active")
      |> Map.put_new(:visibility, "private")
      |> Map.put_new(:settings, %{})
      |> Map.put_new(:metadata, %{})

    do_create_knowledge_scope(attrs, @public_id_collision_attempts)
  end

  defp do_create_assistant(_attrs, 0), do: {:error, :public_id_collision}

  defp do_create_assistant(attrs, attempts) do
    %Assistant{}
    |> Assistant.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, assistant} ->
        {:ok, assistant}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_create_assistant(attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp do_create_knowledge_scope(_attrs, 0), do: {:error, :public_id_collision}

  defp do_create_knowledge_scope(attrs, attempts) do
    %KnowledgeScope{}
    |> KnowledgeScope.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, scope} ->
        {:ok, scope}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_create_knowledge_scope(attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp get_owner_assistant(scope_type, owner_id, role, opts \\ [])

  defp get_owner_assistant(:tenant, tenant_id, role, opts) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "tenant" and assistant.tenant_id == ^tenant_id and
        assistant.role == ^role
    )
    |> filter_assistants(opts)
    |> Repo.one()
  end

  defp get_owner_assistant(:organization, organization_id, role, opts) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "organization" and
        assistant.organization_id == ^organization_id and assistant.role == ^role
    )
    |> filter_assistants(opts)
    |> Repo.one()
  end

  defp filter_assistants(query, opts) do
    Enum.reduce(opts, query, fn
      {:scope_type, scope_type}, query ->
        where(query, [assistant], assistant.scope_type == ^scope_type)

      {:role, role}, query ->
        where(query, [assistant], assistant.role == ^role)

      {:status, status}, query ->
        where(query, [assistant], assistant.status == ^status)

      {:tenant_id, tenant_id}, query ->
        where(query, [assistant], assistant.tenant_id == ^tenant_id)

      {:organization_id, organization_id}, query ->
        where(query, [assistant], assistant.organization_id == ^organization_id)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_knowledge_scopes(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query ->
        where(query, [scope], scope.status == ^status)

      {:organization_id, organization_id}, query ->
        where(query, [scope], scope.organization_id == ^organization_id)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_scope_tenants(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [scope_tenant], scope_tenant.status == ^status)
      {_key, _value}, query -> query
    end)
  end

  defp validate_scope_tenant_allowed(%KnowledgeScope{status: "disabled"}, _tenant_id),
    do: {:error, :knowledge_scope_inactive}

  defp validate_scope_tenant_allowed(
         %KnowledgeScope{assistant: %Assistant{status: "disabled"}},
         _tenant_id
       ),
       do: {:error, :assistant_inactive}

  defp validate_scope_tenant_allowed(
         %KnowledgeScope{assistant: %Assistant{scope_type: "tenant"} = assistant},
         tenant_id
       ) do
    if assistant.tenant_id == tenant_id, do: :ok, else: {:error, :tenant_outside_scope}
  end

  defp validate_scope_tenant_allowed(
         %KnowledgeScope{assistant: %Assistant{scope_type: "organization"} = assistant},
         tenant_id
       ) do
    with %Organization{status: "active"} = organization <-
           Repo.get(Organization, assistant.organization_id),
         membership when not is_nil(membership) <-
           Repo.get_by(OrganizationTenant,
             organization_id: organization.id,
             tenant_id: tenant_id
           ),
         true <- membership.status == "active" do
      :ok
    else
      %Organization{} -> {:error, :organization_inactive}
      nil -> {:error, :tenant_outside_organization}
      false -> {:error, :tenant_outside_organization}
    end
  end

  defp validate_scope_tenant_allowed(_scope, _tenant_id), do: {:error, :invalid_scope}

  defp ensure_scope_owner_active(%Assistant{scope_type: "tenant", tenant_id: tenant_id}) do
    case Repo.get(Tenant, tenant_id) do
      %Tenant{status: "active"} -> :ok
      %Tenant{} -> {:error, :tenant_inactive}
      nil -> {:error, :tenant_not_found}
    end
  end

  defp ensure_scope_owner_active(%Assistant{
         scope_type: "organization",
         organization_id: organization_id
       }) do
    case Repo.get(Organization, organization_id) do
      %Organization{status: "active"} -> :ok
      %Organization{} -> {:error, :organization_inactive}
      nil -> {:error, :organization_not_found}
    end
  end

  defp get_scope_tenant(%KnowledgeScope{} = scope, tenant_id) do
    Repo.get_by(KnowledgeScopeTenant, knowledge_scope_id: scope.id, tenant_id: tenant_id)
  end

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp unique_owner_conflict?(changeset) do
    Keyword.has_key?(changeset.errors, :tenant_id) or
      Keyword.has_key?(changeset.errors, :organization_id)
  end

  defp ensure_profile_assistant(%Assistant{} = assistant, %ExpertiseProfile{} = profile) do
    if profile.assistant_id == assistant.id, do: :ok, else: {:error, :not_found}
  end

  defp scope_tenant_attrs(attrs) do
    attrs = Map.new(attrs || %{})

    %{}
    |> maybe_put(:priority, attrs[:priority] || attrs["priority"])
    |> maybe_put(:metadata, attrs[:metadata] || attrs["metadata"])
  end

  defp maybe_put(attrs, _key, nil), do: attrs
  defp maybe_put(attrs, _key, ""), do: attrs
  defp maybe_put(attrs, key, value), do: Map.put(attrs, key, value)
end
