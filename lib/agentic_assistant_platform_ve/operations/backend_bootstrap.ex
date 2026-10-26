defmodule AgenticAssistantPlatformVe.Operations.BackendBootstrap do
  @moduledoc "Provisions an isolated synthetic tenant without legacy runtime seeding."

  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.RAG.Chunks
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  def run(attrs, path) when is_map(attrs) and is_binary(path) do
    with {:ok, path} <- absolute_path(path),
         :ok <- validate_identity(attrs),
         :ok <- private_directory(path),
         {:ok, io} <- open_handoff(path) do
      provision_with_handoff(attrs, path, io)
    end
  end

  # Local CLI only: run/2 validated the private owned parent and exclusively
  # created this file. Set 0600 before tokens exist; rollback removes only this
  # invocation's new handoff. Re-review if an HTTP/job caller is introduced.
  # sobelow_skip ["Traversal.FileModule"]
  defp provision_with_handoff(attrs, path, io) do
    result =
      try do
        with :ok <- File.chmod(path, 0o600) do
          Repo.transaction(fn -> provision(attrs, io) end)
        else
          _ -> {:error, :handoff_unavailable}
        end
      rescue
        _ -> {:error, :bootstrap_unavailable}
      catch
        _, _ -> {:error, :bootstrap_unavailable}
      after
        File.close(io)
      end

    if match?({:error, _}, result), do: File.rm(path)
    result
  end

  defp provision(attrs, io) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1), hashtext($2))", [
      "assistant.bootstrap",
      attrs.qa_id
    ])

    if Repo.exists?(
         from t in Tenant, where: fragment("? ->> 'backend_qa_id' = ?", t.settings, ^attrs.qa_id)
       ) do
      Repo.rollback(:already_bootstrapped)
    end

    tenant =
      expect(
        Tenants.create_tenant(%{
          name: attrs.name,
          settings: %{"backend_qa_id" => attrs.qa_id}
        })
      )

    scope = Tenants.scope_for_tenant(tenant)
    origin = expect(Tenants.add_origin(scope, %{origin: attrs.origin, status: "active"}))

    widget =
      expect(
        ApiKeys.create_key(scope, "widget", %{name: "Backend QA chat", scopes: ["widget:chat"]})
      )

    catalog =
      expect(
        ApiKeys.create_key(scope, "integration", %{
          name: "Backend QA search",
          scopes: ["integration:catalog:read"]
        })
      )

    if Map.get(attrs, :sample_product, false), do: sample_product(scope, origin.origin)

    public = %{tenant_public_id: tenant.public_id, origin: origin.origin}

    payload =
      Map.merge(public, %{widget_token: widget.raw_token, catalog_read_token: catalog.raw_token})

    with :ok <- IO.binwrite(io, Jason.encode!(payload)),
         :ok <- :file.sync(io) do
      public
    else
      _ -> Repo.rollback(:handoff_unavailable)
    end
  end

  defp sample_product(scope, origin) do
    setting =
      expect(
        Ecommerce.create_connection_setting(scope, %{
          name: "Synthetic QA catalog",
          provider: "custom",
          source_store_id: "synthetic-backend-qa",
          base_url: "http://127.0.0.1:9",
          status: "disabled",
          metadata: %{"public_storefront_base_url" => origin}
        })
      )

    product = %Product{
      contract_version: "2026-05-07",
      external_id: "qa-linterna",
      name: "Linterna QA",
      description: "Producto sintético para verificar búsqueda local.",
      slug: "qa-linterna",
      status: "active",
      purchasable: false,
      in_stock: false,
      currency: "USD",
      price_min: "0.00",
      price_max: nil,
      updated_at: DateTime.utc_now(:second),
      checksum: "synthetic-backend-qa-v1",
      url: origin <> "/products/qa-linterna"
    }

    {_action, document} =
      expect(Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false))

    expect(Chunks.upsert_product_chunks(scope, document))
  end

  defp expect({:ok, value}), do: value
  defp expect(_), do: Repo.rollback(:invalid_bootstrap)

  defp validate_identity(%{qa_id: id, name: name, origin: origin})
       when is_binary(id) and is_binary(name) and is_binary(origin) do
    if Regex.match?(~r/\A[a-zA-Z0-9_-]{1,64}\z/, id), do: :ok, else: {:error, :invalid_bootstrap}
  end

  defp validate_identity(_), do: {:error, :invalid_bootstrap}

  defp private_directory(path) do
    parent = Path.dirname(path)

    with {root, 0} <- System.cmd("git", ["rev-parse", "--show-toplevel"], stderr_to_stdout: true),
         false <- String.starts_with?(path, String.trim(root) <> "/"),
         true <- directory_chain?(parent),
         {:ok, %{type: :directory, mode: mode, uid: uid}} <- File.lstat(parent),
         true <- Bitwise.band(mode, 0o077) == 0,
         {current_uid, 0} <- System.cmd("id", ["-u"]),
         true <- uid == String.to_integer(String.trim(current_uid)) do
      :ok
    else
      _ -> {:error, :private_directory_required}
    end
  rescue
    _ -> {:error, :private_directory_required}
  end

  defp absolute_path(path) do
    if Path.type(path) == :absolute,
      do: {:ok, Path.expand(path)},
      else: {:error, :private_directory_required}
  end

  defp directory_chain?(parent) do
    parent
    |> Path.split()
    |> Enum.scan(fn part, prefix -> Path.join(prefix, part) end)
    |> Enum.all?(fn path -> match?({:ok, %{type: :directory}}, File.lstat(path)) end)
  end

  # Local CLI only: run/2 requires an absolute path outside the actual checkout,
  # no symlink ancestors, and an owned private parent. Exclusive open refuses
  # existing files/symlinks. No request or job can provide this path.
  # sobelow_skip ["Traversal.FileModule"]
  defp open_handoff(path) do
    case File.open(path, [:write, :binary, :exclusive]) do
      {:ok, io} -> {:ok, io}
      {:error, :eexist} -> {:error, :handoff_exists}
      _ -> {:error, :handoff_unavailable}
    end
  end
end
