defmodule AgenticAssistantPlatformVe.CatalogTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  import Mox

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SearchText
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Ecommerce.Error

  setup :verify_on_exit!

  describe "search text" do
    test "build/1 creates deterministic searchable text from safe product fields" do
      product = ecommerce_product(name: "Black Shirt", tags: ["cotton", "daily"])

      searchable_text = SearchText.build(product)

      assert searchable_text =~ "Black Shirt"
      assert searchable_text =~ "cotton"
      assert searchable_text =~ "Size"
      assert searchable_text == SearchText.build(product)
      refute searchable_text =~ "aapv_int"
    end
  end

  describe "product documents" do
    test "upsert_product/4 stores products by tenant and connection" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      product = ecommerce_product(external_id: "prod_123", name: "Black Shirt")

      assert {:ok, {:inserted, %ProductDocument{} = document}} =
               Catalog.upsert_product(scope, setting, product)

      assert document.tenant_id == scope.tenant_id
      assert document.ecommerce_connection_setting_id == setting.id
      assert document.external_id == "prod_123"
      assert document.name == "Black Shirt"
      assert document.price_min == Decimal.new("12.00")
      assert document.catalog_status == "active"
      assert document.url == "https://store.example.com/products/prod_123"
      assert document.searchable_text =~ "Black Shirt"
      assert document.options == %{"items" => [%{"name" => "Size", "values" => ["M"]}]}

      assert [^document] = Catalog.list_products(scope)
      assert [] = Catalog.list_products(other_scope)
      assert Catalog.get_product(other_scope, document.id) == nil

      assert {:error, :not_found} =
               Catalog.get_product_by_external_id(other_scope, setting, "prod_123")
    end

    test "upsert_product/4 preserves optional reference pricing metadata" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)

      product =
        ecommerce_product(
          external_id: "prod_priced",
          currency: "VES",
          price_min: "1310.40",
          price_max: "1310.40",
          reference_currency: "USD",
          reference_price_min: "12.00",
          reference_price_max: "12.00",
          exchange_rate: "109.20",
          exchange_rate_updated_at: ~U[2026-05-07 00:00:00Z],
          price_updated_at: ~U[2026-05-07 00:00:00Z]
        )

      assert {:ok, {:inserted, %ProductDocument{} = document}} =
               Catalog.upsert_product(scope, setting, product)

      assert document.metadata["price_reference"] == %{
               "reference_currency" => "USD",
               "reference_price_min" => "12.00",
               "reference_price_max" => "12.00",
               "exchange_rate" => "109.20",
               "exchange_rate_updated_at" => "2026-05-07T00:00:00Z",
               "price_updated_at" => "2026-05-07T00:00:00Z"
             }
    end

    test "upsert_product/4 is checksum-aware and can reactivate soft-deleted products" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      product = ecommerce_product(external_id: "prod_123", checksum: "sha256:a")

      assert {:ok, {:inserted, document}} = Catalog.upsert_product(scope, setting, product)
      assert {:ok, {:unchanged, unchanged}} = Catalog.upsert_product(scope, setting, product)
      assert unchanged.id == document.id

      assert {:ok, 1} =
               Catalog.soft_delete_missing_products(scope, setting, [],
                 synced_at: ~U[2026-05-08 00:00:00Z]
               )

      assert Catalog.get_product(scope, document.id).catalog_status == "deleted"

      updated_product = %{product | name: "Updated Shirt", checksum: "sha256:b"}

      assert {:ok, {:updated, reactivated}} =
               Catalog.upsert_product(scope, setting, updated_product)

      assert reactivated.id == document.id
      assert reactivated.name == "Updated Shirt"
      assert reactivated.catalog_status == "active"
    end

    test "list_products/2 supports tenant-scoped search and status filters" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      black = ecommerce_product(external_id: "prod_black", name: "Black Shirt")
      red = ecommerce_product(external_id: "prod_red", name: "Red Shoes", checksum: "sha256:red")

      assert {:ok, {:inserted, black_document}} = Catalog.upsert_product(scope, setting, black)
      assert {:ok, {:inserted, red_document}} = Catalog.upsert_product(scope, setting, red)
      assert {:ok, 1} = Catalog.soft_delete_missing_products(scope, setting, ["prod_black"])

      assert [^black_document] = Catalog.list_products(scope, search: "Black")
      assert [deleted] = Catalog.list_products(scope, catalog_status: "deleted")
      assert deleted.id == red_document.id
    end
  end

  describe "sync_products/4" do
    test "syncs paginated provider products into the catalog read model" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      token = "aapv_int_runtime_secret"
      product_a = ecommerce_product(external_id: "prod_a", checksum: "sha256:a")
      product_b = ecommerce_product(external_id: "prod_b", checksum: "sha256:b")

      AgenticAssistantPlatformVe.Ecommerce.MockProvider
      |> expect(:list_products, 2, fn connection, opts ->
        assert connection.token == token

        case Keyword.get(opts, :cursor) do
          nil -> {:ok, product_page([product_a], has_more: true, next_cursor: "page_2")}
          "page_2" -> {:ok, product_page([product_b], has_more: false, previous_cursor: "page_1")}
        end
      end)

      assert {:ok, %{sync_run: %SyncRun{} = sync_run}} =
               Catalog.sync_products(scope, setting, token, max_pages: 5)

      assert sync_run.status == "succeeded"
      assert sync_run.products_seen == 2
      assert sync_run.products_inserted == 2
      assert sync_run.products_updated == 0
      assert sync_run.products_soft_deleted == 0

      assert Enum.map(Catalog.list_products(scope), & &1.external_id) == ["prod_a", "prod_b"]
    end

    test "repeat sync is idempotent, updates changed products, and soft deletes unseen products" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      token = "aapv_int_runtime_secret"
      product_a = ecommerce_product(external_id: "prod_a", checksum: "sha256:a")
      product_b = ecommerce_product(external_id: "prod_b", checksum: "sha256:b")

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn _connection,
                                                                                   _opts ->
        {:ok, product_page([product_a, product_b])}
      end)

      assert {:ok, %{sync_run: first_run}} = Catalog.sync_products(scope, setting, token)
      assert first_run.products_inserted == 2

      updated_a = %{product_a | name: "Updated A", checksum: "sha256:a2"}

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn _connection,
                                                                                   _opts ->
        {:ok, product_page([updated_a])}
      end)

      assert {:ok, %{sync_run: second_run}} = Catalog.sync_products(scope, setting, token)
      assert second_run.products_seen == 1
      assert second_run.products_inserted == 0
      assert second_run.products_updated == 1
      assert second_run.products_soft_deleted == 1

      assert Catalog.get_product_by_external_id(scope, setting, "prod_a").name == "Updated A"

      assert Catalog.get_product_by_external_id(scope, setting, "prod_b").catalog_status ==
               "deleted"

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn _connection,
                                                                                   _opts ->
        {:ok, product_page([product_b])}
      end)

      assert {:ok, %{sync_run: third_run}} = Catalog.sync_products(scope, setting, token)
      assert third_run.products_updated == 1

      assert Catalog.get_product_by_external_id(scope, setting, "prod_b").catalog_status ==
               "active"
    end

    test "failed sync creates a failed run and does not soft-delete existing products" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      token = "aapv_int_runtime_secret"
      product = ecommerce_product(external_id: "prod_a")

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn _connection,
                                                                                   _opts ->
        {:ok, product_page([product])}
      end)

      assert {:ok, _result} = Catalog.sync_products(scope, setting, token)

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn _connection,
                                                                                   _opts ->
        {:error, Error.unauthorized()}
      end)

      assert {:error, %{sync_run: failed_run, reason: %Error{type: :unauthorized}}} =
               Catalog.sync_products(scope, setting, token)

      assert failed_run.status == "failed"
      assert failed_run.error_type == "unauthorized"
      refute failed_run.error_message =~ token

      assert Catalog.get_product_by_external_id(scope, setting, "prod_a").catalog_status ==
               "active"
    end

    test "failure on page two preserves unseen indexed products" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      unseen = ecommerce_product(external_id: "spree_product_42", name: "Franela conservada")

      assert {:ok, {:inserted, document}} =
               Catalog.upsert_product(scope, setting, unseen, enqueue_chunk_index?: false)

      assert {:ok, _} = AgenticAssistantPlatformVe.RAG.refresh_product_chunks(scope, document)

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, 2, fn _, opts ->
        case Keyword.get(opts, :cursor) do
          nil ->
            {:ok,
             product_page([ecommerce_product(external_id: "spree_product_43")],
               has_more: true,
               next_cursor: "page_2"
             )}

          "page_2" ->
            {:error, Error.unauthorized()}
        end
      end)

      assert {:error, %{sync_run: %{status: "failed"}}} =
               Catalog.sync_products(scope, setting, "synthetic-token")

      assert Catalog.get_product(scope, document.id).catalog_status == "active"
      chunks = AgenticAssistantPlatformVe.RAG.Chunks.list_chunks(scope)
      assert chunks != []
      assert Enum.all?(chunks, &(&1.chunk_status == "active"))

      assert {:ok, context} =
               AgenticAssistantPlatformVe.RAG.retrieve_products(scope, "franela conservada",
                 use_chunks: true,
                 use_embeddings: false
               )

      assert Enum.any?(context.results, &(&1.product.id == document.id))
    end

    test "detects provider pagination loops" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      token = "aapv_int_runtime_secret"
      product = ecommerce_product(external_id: "prod_a")

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, 2, fn _connection,
                                                                                      _opts ->
        {:ok, product_page([product], has_more: true, next_cursor: "same_cursor")}
      end)

      assert {:error, %{sync_run: failed_run, reason: {:bad_pagination, _message}}} =
               Catalog.sync_products(scope, setting, token, max_pages: 5)

      assert failed_run.status == "failed"
      assert failed_run.error_type == "bad_pagination"
    end
  end

  describe "sync_product/5 and soft_delete_product/4" do
    test "fetches one provider product and upserts it through the catalog path" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      token = "aapv_int_runtime_secret"
      product = ecommerce_product(external_id: "prod_one", checksum: "sha256:one")

      expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :get_product, fn connection,
                                                                                 external_id,
                                                                                 _opts ->
        assert connection.token == token
        assert external_id == "prod_one"
        {:ok, product}
      end)

      assert {:ok, {:inserted, %ProductDocument{} = document}} =
               Catalog.sync_product(scope, setting, token, "prod_one",
                 enqueue_chunk_index?: false
               )

      assert document.external_id == "prod_one"
      assert document.catalog_status == "active"
    end

    test "soft_delete_product/4 is tenant scoped and idempotent" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      setting = connection_setting_fixture(scope)
      product = ecommerce_product(external_id: "prod_deleted")

      assert {:ok, {:inserted, document}} =
               Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

      assert {:error, :not_found} =
               Catalog.soft_delete_product(other_scope, setting, "prod_deleted")

      assert {:ok, {:deleted, deleted}} =
               Catalog.soft_delete_product(scope, setting, "prod_deleted")

      assert deleted.id == document.id
      assert deleted.catalog_status == "deleted"
      assert deleted.source_status == "deleted"

      assert {:ok, {:deleted, _deleted_again}} =
               Catalog.soft_delete_product(scope, setting, "prod_deleted")

      assert {:ok, :not_found} = Catalog.soft_delete_product(scope, setting, "missing")
    end
  end
end
