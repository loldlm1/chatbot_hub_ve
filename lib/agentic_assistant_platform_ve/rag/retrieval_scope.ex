defmodule AgenticAssistantPlatformVe.RAG.RetrievalScope do
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @enforce_keys [:scope_type, :allowed_tenant_ids]
  defstruct [
    :scope_type,
    :tenant_scope,
    :tenant_id,
    :tenant_public_id,
    :organization_id,
    :organization_public_id,
    :assistant_id,
    :assistant_public_id,
    :role,
    allowed_tenant_ids: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          scope_type: String.t(),
          tenant_scope: Scope.t() | nil,
          tenant_id: integer() | nil,
          tenant_public_id: String.t() | nil,
          organization_id: integer() | nil,
          organization_public_id: String.t() | nil,
          assistant_id: integer() | nil,
          assistant_public_id: String.t() | nil,
          role: String.t() | nil,
          allowed_tenant_ids: [integer()],
          metadata: map()
        }

  def from(%Scope{} = scope), do: {:ok, from_tenant_scope(scope)}
  def from(%RuntimeScope{} = scope), do: {:ok, from_runtime_scope(scope)}
  def from(%__MODULE__{} = scope), do: {:ok, scope}
  def from(_scope), do: {:error, :invalid_retrieval_scope}

  def from_tenant_scope(%Scope{} = scope) do
    allowed_tenant_ids = normalize_tenant_ids([scope.tenant_id])

    %__MODULE__{
      scope_type: "tenant",
      tenant_scope: scope,
      tenant_id: scope.tenant_id,
      tenant_public_id: scope.tenant_public_id,
      allowed_tenant_ids: allowed_tenant_ids,
      metadata: %{
        "scope_type" => "tenant",
        "tenant_public_id" => scope.tenant_public_id,
        "allowed_tenant_count" => length(allowed_tenant_ids)
      }
    }
  end

  def from_runtime_scope(%RuntimeScope{scope_type: "tenant"} = scope) do
    allowed_tenant_ids = normalize_tenant_ids([scope.tenant_id])

    %__MODULE__{
      scope_type: "tenant",
      tenant_id: scope.tenant_id,
      tenant_public_id: scope.tenant_public_id,
      assistant_id: scope.assistant_id,
      assistant_public_id: scope.assistant_public_id,
      role: scope.role,
      allowed_tenant_ids: allowed_tenant_ids,
      metadata: %{
        "scope_type" => "tenant",
        "tenant_public_id" => scope.tenant_public_id,
        "assistant_public_id" => scope.assistant_public_id,
        "assistant_role" => scope.role,
        "allowed_tenant_count" => length(allowed_tenant_ids)
      }
    }
  end

  def from_runtime_scope(%RuntimeScope{scope_type: "organization"} = scope) do
    allowed_tenant_ids = normalize_tenant_ids(scope.allowed_tenant_ids)

    %__MODULE__{
      scope_type: "organization",
      organization_id: scope.organization_id,
      organization_public_id: scope.organization_public_id,
      assistant_id: scope.assistant_id,
      assistant_public_id: scope.assistant_public_id,
      role: scope.role,
      allowed_tenant_ids: allowed_tenant_ids,
      metadata: %{
        "scope_type" => "organization",
        "organization_public_id" => scope.organization_public_id,
        "assistant_public_id" => scope.assistant_public_id,
        "assistant_role" => scope.role,
        "allowed_tenant_count" => length(allowed_tenant_ids)
      }
    }
  end

  def tenant?(%__MODULE__{scope_type: "tenant"}), do: true
  def tenant?(%__MODULE__{}), do: false

  def organization?(%__MODULE__{scope_type: "organization"}), do: true
  def organization?(%__MODULE__{}), do: false

  def empty?(%__MODULE__{allowed_tenant_ids: []}), do: true
  def empty?(%__MODULE__{}), do: false

  def safe_metadata(%__MODULE__{} = scope), do: scope.metadata || %{}

  def cache_identity(%__MODULE__{scope_type: "tenant", tenant_id: tenant_id}) do
    {:tenant, tenant_id}
  end

  def cache_identity(%__MODULE__{scope_type: "organization"} = scope) do
    {:organization, scope.organization_id, scope.assistant_id, scope.allowed_tenant_ids}
  end

  def trace_owner_attrs(%__MODULE__{scope_type: "tenant"} = scope) do
    %{
      scope_type: "tenant",
      tenant_id: scope.tenant_id,
      organization_id: nil,
      assistant_id: scope.assistant_id
    }
  end

  def trace_owner_attrs(%__MODULE__{scope_type: "organization"} = scope) do
    %{
      scope_type: "organization",
      tenant_id: nil,
      organization_id: scope.organization_id,
      assistant_id: scope.assistant_id
    }
  end

  defp normalize_tenant_ids(ids) do
    ids
    |> List.wrap()
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
    |> Enum.uniq()
    |> Enum.sort()
  end
end
