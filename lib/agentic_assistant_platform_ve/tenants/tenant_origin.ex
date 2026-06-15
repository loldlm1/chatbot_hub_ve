defmodule AgenticAssistantPlatformVe.Tenants.TenantOrigin do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active disabled)
  @origin_error "must be a valid http or https origin without a path"

  schema "tenant_origins" do
    field :origin, :string
    field :status, :string, default: "active"

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(origin, attrs) do
    origin
    |> cast(attrs, [:origin, :status])
    |> update_change(:origin, &normalize_origin!/1)
    |> validate_required([:tenant_id, :origin, :status])
    |> validate_origin()
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:origin, name: :tenant_origins_tenant_id_origin_index)
    |> foreign_key_constraint(:tenant_id)
    |> check_constraint(:status, name: :tenant_origins_status_check)
  end

  def normalize_origin(origin) when is_binary(origin) do
    origin
    |> String.trim()
    |> normalize_uri()
  end

  def normalize_origin(_origin), do: :error

  defp normalize_origin!(origin) do
    case normalize_origin(origin) do
      {:ok, normalized} -> normalized
      :error -> origin
    end
  end

  defp normalize_uri(""), do: :error

  defp normalize_uri(origin) do
    uri = URI.parse(origin)
    scheme = uri.scheme && String.downcase(uri.scheme)
    host = uri.host && String.downcase(uri.host)

    if valid_origin_uri?(uri, scheme, host) do
      {:ok, build_origin(scheme, host, uri.port)}
    else
      :error
    end
  end

  defp valid_origin_uri?(uri, scheme, host) do
    scheme in ~w(http https) and
      is_binary(host) and host != "" and
      uri.userinfo in [nil, ""] and
      uri.query in [nil, ""] and
      uri.fragment in [nil, ""] and
      uri.path in [nil, "", "/"]
  end

  defp build_origin("http", host, 80), do: build_origin("http", host, nil)
  defp build_origin("https", host, 443), do: build_origin("https", host, nil)
  defp build_origin(scheme, host, nil), do: scheme <> "://" <> host

  defp build_origin(scheme, host, port),
    do: scheme <> "://" <> host <> ":" <> Integer.to_string(port)

  defp validate_origin(changeset) do
    validate_change(changeset, :origin, fn :origin, origin ->
      case normalize_origin(origin) do
        {:ok, _origin} -> []
        :error -> [origin: @origin_error]
      end
    end)
  end
end
