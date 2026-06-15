defmodule AgenticAssistantPlatformVe.Assistants.RuntimeScope do
  @enforce_keys [:scope_type, :assistant_id, :assistant_public_id, :role, :allowed_tenant_ids]
  defstruct [
    :scope_type,
    :assistant_id,
    :assistant_public_id,
    :role,
    :tenant_id,
    :tenant_public_id,
    :organization_id,
    :organization_public_id,
    allowed_tenant_ids: []
  ]

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @type t :: %__MODULE__{
          scope_type: String.t(),
          assistant_id: integer(),
          assistant_public_id: String.t(),
          role: String.t(),
          tenant_id: integer() | nil,
          tenant_public_id: String.t() | nil,
          organization_id: integer() | nil,
          organization_public_id: String.t() | nil,
          allowed_tenant_ids: [integer()]
        }

  def from_tenant_scope(%Scope{} = scope) do
    with {:ok, %Assistant{} = assistant} <- Assistants.ensure_default_tenant_assistant(scope),
         {:ok, allowed_tenant_ids} <- Assistants.active_knowledge_scope_tenant_ids(assistant) do
      {:ok,
       %__MODULE__{
         scope_type: "tenant",
         assistant_id: assistant.id,
         assistant_public_id: assistant.public_id,
         role: assistant.role,
         tenant_id: scope.tenant_id,
         tenant_public_id: scope.tenant_public_id,
         allowed_tenant_ids: allowed_tenant_ids
       }}
    end
  end

  def from_organization(%Organization{} = organization) do
    with {:ok, %Assistant{} = assistant} <-
           Assistants.ensure_default_organization_assistant(organization) do
      from_organization_assistant(assistant)
    end
  end

  def from_organization_assistant(%Assistant{scope_type: "organization"} = assistant) do
    assistant = Repo.preload(assistant, :organization)

    with %Organization{status: "active"} = organization <- assistant.organization,
         {:ok, allowed_tenant_ids} <- Assistants.active_knowledge_scope_tenant_ids(assistant) do
      {:ok,
       %__MODULE__{
         scope_type: "organization",
         assistant_id: assistant.id,
         assistant_public_id: assistant.public_id,
         role: assistant.role,
         organization_id: organization.id,
         organization_public_id: organization.public_id,
         allowed_tenant_ids: allowed_tenant_ids
       }}
    else
      %Organization{} -> {:error, :organization_inactive}
      %Ecto.Association.NotLoaded{} -> {:error, :organization_not_found}
      nil -> {:error, :organization_not_found}
      {:error, _reason} = error -> error
    end
  end

  def from_organization_assistant(%Assistant{}), do: {:error, :invalid_assistant_scope}

  def owner_attrs(%__MODULE__{scope_type: "tenant"} = scope) do
    %{
      scope_type: "tenant",
      tenant_id: scope.tenant_id,
      organization_id: nil,
      assistant_id: scope.assistant_id
    }
  end

  def owner_attrs(%__MODULE__{scope_type: "organization"} = scope) do
    %{
      scope_type: "organization",
      tenant_id: nil,
      organization_id: scope.organization_id,
      assistant_id: scope.assistant_id
    }
  end

  def tenant_runtime?(%__MODULE__{scope_type: "tenant"}), do: true
  def tenant_runtime?(%__MODULE__{}), do: false

  def organization_runtime?(%__MODULE__{scope_type: "organization"}), do: true
  def organization_runtime?(%__MODULE__{}), do: false

  def from_tenant(%Tenant{} = tenant) do
    tenant
    |> AgenticAssistantPlatformVe.Tenants.scope_for_tenant()
    |> from_tenant_scope()
  end
end
