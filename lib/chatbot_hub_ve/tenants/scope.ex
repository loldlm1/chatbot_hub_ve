defmodule ChatbotHubVe.Tenants.Scope do
  alias ChatbotHubVe.Tenants.Tenant

  @enforce_keys [:tenant_id, :tenant_public_id, :status, :tier]
  defstruct [:tenant_id, :tenant_public_id, :status, :tier]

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
