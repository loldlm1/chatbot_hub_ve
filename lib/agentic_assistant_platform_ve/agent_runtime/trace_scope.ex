defmodule AgenticAssistantPlatformVe.AgentRuntime.TraceScope do
  @moduledoc "Snapshots a unique configured native commerce identity; missing historical evidence grants no merchant access."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting

  def bind_storefront(%{tenant_id: id} = run) when is_integer(id) do
    candidates =
      Repo.all(
        from(c in ConnectionSetting,
          where: c.tenant_id == ^id and c.status == "active" and c.provider == "spree_store_ve",
          select: {c.source_store_id, c.base_url},
          limit: 2
        ),
        log: false
      )

    case candidates do
      [{store, url}] when is_binary(store) and byte_size(store) > 0 ->
        uri = URI.parse(url)

        if uri.scheme == "https" and is_binary(uri.host) and is_nil(uri.userinfo),
          do: %{
            run
            | commerce_store_id: store,
              commerce_issuer: URI.to_string(%{uri | path: nil, query: nil, fragment: nil})
          },
          else: run

      _ ->
        run
    end
  end

  def bind_storefront(run), do: run
end
