defmodule AgenticAssistantPlatformVe.RAG.CacheTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.RAG.Cache

  test "get/2 returns hits before ttl and misses after expiry" do
    table = :"rag_cache_test_#{System.unique_integer([:positive])}"
    :ets.new(table, [:named_table, :public])
    on_exit(fn -> if :ets.whereis(table) != :undefined, do: :ets.delete(table) end)

    assert :ok = Cache.put(:query_key, "context", table: table, ttl_ms: 100)
    assert {:hit, "context"} = Cache.get(:query_key, table: table)

    Process.sleep(150)

    assert :miss = Cache.get(:query_key, table: table)
  end

  test "get/2 misses cleanly when cache table is unavailable" do
    assert :miss = Cache.get(:missing_key, table: :missing_rag_cache_table)
  end
end
