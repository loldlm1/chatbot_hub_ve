defmodule AgenticAssistantPlatformVe.Tenants.Scope do
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @enforce_keys [:tenant_id, :tenant_public_id, :status, :tier]
  defstruct [:tenant_id, :tenant_public_id, :status, :tier]

  @type t :: %__MODULE__{
          tenant_id: integer(),
          tenant_public_id: String.t(),
          status: String.t(),
          tier: String.t()
        }

  def from_tenant(%Tenant{} = tenant) do
    %__MODULE__{
      tenant_id: tenant.id,
      tenant_public_id: tenant.public_id,
      status: tenant.status,
      tier: tenant.tier
    }
  end

  def active?(%__MODULE__{status: "active"}), do: true
  def active?(%__MODULE__{}), do: false
end
