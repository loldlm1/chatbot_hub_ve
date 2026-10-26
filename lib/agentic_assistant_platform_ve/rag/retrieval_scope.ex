defmodule AgenticAssistantPlatformVe.RAG.RetrievalScope do
  @moduledoc "Derived singleton scope. Public contexts accept fresh tenant scope only."
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  @enforce_keys [:scope_type, :allowed_tenant_ids]
  defstruct [
    :scope_type,
    :tenant_scope,
    :tenant_id,
    :tenant_public_id,
    allowed_tenant_ids: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          scope_type: String.t(),
          tenant_scope: Scope.t(),
          tenant_id: integer(),
          tenant_public_id: String.t(),
          allowed_tenant_ids: [integer()],
          metadata: map()
        }

  def from(%Scope{} = scope) do
    with {:ok, current} <- Tenants.ensure_active_scope(scope),
         do: {:ok, from_tenant_scope(current)}
  end

  def from(_), do: {:error, :invalid_retrieval_scope}

  def from_tenant_scope(%Scope{} = scope) do
    %__MODULE__{
      scope_type: "tenant",
      tenant_scope: scope,
      tenant_id: scope.tenant_id,
      tenant_public_id: scope.tenant_public_id,
      allowed_tenant_ids: [scope.tenant_id],
      metadata: %{
        "scope_type" => "tenant",
        "tenant_public_id" => scope.tenant_public_id,
        "allowed_tenant_count" => 1
      }
    }
  end

  def empty?(%__MODULE__{allowed_tenant_ids: ids}), do: ids == []
  def safe_metadata(%__MODULE__{metadata: metadata}), do: metadata
  def cache_identity(%__MODULE__{tenant_id: id}), do: {:tenant, id}
  def trace_owner_attrs(%__MODULE__{tenant_id: id}), do: %{tenant_id: id}
end
