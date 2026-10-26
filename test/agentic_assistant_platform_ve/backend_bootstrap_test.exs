defmodule AgenticAssistantPlatformVe.BackendBootstrapTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureLog

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Operations.BackendBootstrap
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  setup do
    dir =
      Path.join(
        System.tmp_dir!(),
        "ve-backend-bootstrap-" <>
          Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
      )

    File.mkdir!(dir)
    File.chmod!(dir, 0o700)
    on_exit(fn -> File.rm_rf!(dir) end)
    attrs = %{qa_id: "backend-qa", name: "Synthetic backend QA", origin: "http://localhost:4100"}
    %{attrs: attrs, handoff: Path.join(dir, "handoff.json"), dir: dir}
  end

  test "bootstrap uses retained contexts, digest keys and a private one-time handoff", ctx do
    before = execution_counts()

    log =
      capture_log(fn ->
        assert {:ok, result} = BackendBootstrap.run(ctx.attrs, ctx.handoff)
        assert Map.keys(result) |> Enum.sort() == [:origin, :tenant_public_id]
        send(self(), {:result, result})
      end)

    assert_receive {:result, result}
    secrets = ctx.handoff |> File.read!() |> Jason.decode!()
    assert Bitwise.band(File.stat!(ctx.handoff).mode, 0o777) == 0o600
    assert secrets["tenant_public_id"] == result.tenant_public_id
    assert {:ok, scope} = Tenants.fetch_scope_by_public_id(result.tenant_public_id)
    assert Enum.map(Tenants.list_origins(scope), & &1.origin) == [ctx.attrs.origin]

    assert {:ok, %{scope: verified}} =
             ApiKeys.verify_widget_token(
               result.tenant_public_id,
               secrets["widget_token"],
               ctx.attrs.origin
             )

    assert verified.tenant_id == scope.tenant_id

    assert {:error, _} =
             ApiKeys.verify_widget_token(
               result.tenant_public_id,
               secrets["widget_token"],
               "https://foreign.example"
             )

    assert {:ok, _} =
             ApiKeys.verify_token(secrets["catalog_read_token"], "integration", [
               "integration:catalog:read"
             ])

    assert {:error, :insufficient_scope} =
             ApiKeys.verify_token(secrets["catalog_read_token"], "integration", [
               "integration:catalog:events"
             ])

    assert Enum.sort(Enum.map(ApiKeys.list_keys(scope), & &1.scopes)) ==
             [["integration:catalog:read"], ["widget:chat"]]

    stored = inspect({Repo.all(Tenant), ApiKeys.list_keys(scope), result}, limit: :infinity)

    for token <- [secrets["widget_token"], secrets["catalog_read_token"]] do
      refute stored =~ token
      refute log =~ token
    end

    assert execution_counts() == before
  end

  test "existing handoff and duplicate QA identities never rotate keys or create tenants", ctx do
    assert {:ok, _} = BackendBootstrap.run(ctx.attrs, ctx.handoff)
    original = File.read!(ctx.handoff)
    count = Repo.aggregate(Tenant, :count)
    assert {:error, :handoff_exists} = BackendBootstrap.run(ctx.attrs, ctx.handoff)
    other = Path.join(ctx.dir, "other.json")
    assert {:error, :already_bootstrapped} = BackendBootstrap.run(ctx.attrs, other)
    refute File.exists?(other)
    assert Repo.aggregate(Tenant, :count) == count
    assert File.read!(ctx.handoff) == original
  end

  test "invalid domain input rolls back and removes only the newly owned handoff", ctx do
    count = Repo.aggregate(Tenant, :count)

    assert {:error, :invalid_bootstrap} =
             BackendBootstrap.run(%{ctx.attrs | name: "x"}, ctx.handoff)

    assert Repo.aggregate(Tenant, :count) == count
    refute File.exists?(ctx.handoff)
  end

  test "symlinks, insecure directories and paths inside the project are rejected", ctx do
    target = Path.join(ctx.dir, "existing.json")
    File.write!(target, "preserve")
    File.ln_s!(target, ctx.handoff)
    assert {:error, :handoff_exists} = BackendBootstrap.run(ctx.attrs, ctx.handoff)
    assert File.read!(target) == "preserve"
    File.rm!(ctx.handoff)
    File.chmod!(ctx.dir, 0o755)
    assert {:error, :private_directory_required} = BackendBootstrap.run(ctx.attrs, ctx.handoff)

    assert {:error, :private_directory_required} =
             BackendBootstrap.run(ctx.attrs, Path.join(File.cwd!(), "bootstrap-secret.json"))
  end

  test "optional synthetic product is lexical, scoped, job-free and preserves zero facts", ctx do
    before = execution_counts()

    assert {:ok, result} =
             BackendBootstrap.run(Map.put(ctx.attrs, :sample_product, true), ctx.handoff)

    assert {:ok, scope} = Tenants.fetch_scope_by_public_id(result.tenant_public_id)
    assert [product] = Catalog.list_products(scope)
    assert Decimal.equal?(product.price_min, Decimal.new("0.00"))
    assert product.in_stock == false
    assert is_nil(product.price_max)
    assert [_ | _] = RAG.Chunks.list_chunks(scope)
    assert {:ok, retrieval} = RAG.retrieve_products(scope, "linterna QA", use_embeddings: false)
    assert [_ | _] = retrieval.citations
    assert {:ok, other} = Tenants.create_tenant(%{name: "Other tenant"})

    assert {:ok, empty} =
             RAG.retrieve_products(Tenants.scope_for_tenant(other), "linterna QA",
               use_embeddings: false
             )

    assert empty.citations == []
    assert execution_counts() == before
  end

  test "an ancestor symlink cannot redirect a private handoff into the checkout", ctx do
    inside =
      Path.join([
        File.cwd!(),
        "tmp",
        "bootstrap-private-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
      ])

    File.mkdir_p!(inside)
    File.chmod!(inside, 0o700)
    on_exit(fn -> File.rm_rf!(inside) end)
    link = Path.join(ctx.dir, "checkout")
    File.ln_s!(File.cwd!(), link)
    aliased = Path.join(link, Path.relative_to(inside, File.cwd!()))

    assert {:error, :private_directory_required} =
             BackendBootstrap.run(ctx.attrs, Path.join(aliased, "handoff.json"))

    refute File.exists?(Path.join(inside, "handoff.json"))
  end

  test "separate database connections serialize concurrent bootstrap identities", ctx do
    id = "concurrent-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    attrs = %{ctx.attrs | qa_id: id}
    parent = self()

    tasks =
      for number <- 1..2 do
        Task.async(fn ->
          Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
            send(parent, {:ready, self(), backend})

            receive do
              :start ->
                BackendBootstrap.run(attrs, Path.join(ctx.dir, "concurrent-#{number}.json"))
            after
              5_000 -> {:error, :test_start_timeout}
            end
          end)
        end)
      end

    try do
      assert_receive {:ready, first, first_backend}, 5_000
      assert_receive {:ready, second, second_backend}, 5_000
      refute first_backend == second_backend
      send(first, :start)
      send(second, :start)
      results = Enum.map(tasks, &Task.await(&1, 10_000))
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :already_bootstrapped})) == 1
      assert length(Path.wildcard(Path.join(ctx.dir, "concurrent-*.json"))) == 1
    after
      for task <- tasks, Process.alive?(task.pid), do: Task.shutdown(task, :brutal_kill)

      Task.async(fn ->
        Ecto.Adapters.SQL.Sandbox.unboxed_run(Repo, fn ->
          from(t in Tenant, where: fragment("? ->> 'backend_qa_id' = ?", t.settings, ^id))
          |> Repo.delete_all()
        end)
      end)
      |> Task.await(10_000)
    end
  end

  defp execution_counts do
    for table <- [
          "assistant_runs",
          "assistant_run_requests",
          "tenant_provider_connections",
          "chat_turns",
          "oban_jobs"
        ],
        into: %{} do
      %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM " <> table)
      {table, count}
    end
  end
end
