defmodule AgenticAssistantPlatformVe.Assistant.LiveAcceptance do
  @moduledoc "Strict prerequisites and content-free evidence for explicitly invoked local QA."
  alias AgenticAssistantPlatformVe.{ApiKeys, Providers, Tenants}
  alias AgenticAssistantPlatformVe.Assistant.LiveBudget

  def handoff(scope, handoff) do
    with true <- handoff["tenant_public_id"] == scope.tenant_public_id,
         {:ok, _} <-
           ApiKeys.verify_widget_token(
             scope.tenant_public_id,
             handoff["widget_token"],
             handoff["origin"]
           ) do
      :ok
    else
      _ -> {:error, :qa_handoff_scope_mismatch}
    end
  end

  def disabled_fallback_proof?(events, turn, attempts, injected, before, after_count) do
    injected and before == after_count and turn.status == "failed" and
      turn.error_type == "provider_unavailable" and attempts != [] and
      Enum.all?(
        attempts,
        &(&1.provider == "openai_codex" and &1.status == "failed" and
            &1.reason == "provider_unavailable" and is_nil(&1.dispatched_at))
      ) and
      Enum.count(events, &(&1["type"] in ~w(turn.completed turn.failed turn.cancelled))) == 1 and
      Enum.any?(
        events,
        &(&1["type"] == "turn.failed" and &1["payload"]["reason"] == "provider_unavailable")
      )
  end

  def connections(scope) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         tenant <- Tenants.get_tenant(scope.tenant_id),
         id when is_binary(id) and id != "" <- tenant.settings["backend_qa_id"] do
      rows = Providers.list(scope)
      primary = Enum.find(rows, &(&1.role == "primary"))
      fallback = Enum.find(rows, &(&1.role == "fallback"))

      cond do
        is_nil(primary) or primary.auth_mode != "oauth" or not primary.enabled or
          primary.state != "ready" or is_nil(primary.account_fingerprint) ->
          {:error, :oauth_required}

        is_nil(fallback) or fallback.model != LiveBudget.model() or
          fallback.auth_mode != "api_key" or fallback.state != "ready" ->
          {:error, :pinned_fallback_required}

        true ->
          {:ok, %{primary: primary, fallback: fallback}}
      end
    else
      _ -> {:error, :synthetic_qa_required}
    end
  end

  def exact_tool_proof?(events) do
    tools =
      for %{"type" => "tool.completed", "payload" => %{"name" => name, "status" => "completed"}} <-
            events,
          do: name

    citations =
      for %{"type" => "turn.completed", "payload" => %{"citations" => rows}} <- events,
          row <- rows,
          do: row

    Enum.all?(~w(search_products read_product_facts), &(&1 in tools)) and
      Enum.any?(
        citations,
        &(&1["external_id"] == "qa-linterna" and &1["facts_source"] == "catalog" and
            &1["currency"] == "USD" and Map.has_key?(&1, "price") and is_nil(&1["price"]) and
            &1["in_stock"] == false and &1["purchasable"] == false)
      )
  end

  def semantic_ready?(runtime, index, chunks) do
    runtime.provider == :bumblebee and runtime.semantic_expected and runtime.serving_running and
      runtime.model == "sentence-transformers/all-MiniLM-L6-v2" and runtime.dimensions == 384 and
      index.semantic_ready and index.active_product_count > 0 and
      index.active_local_hash_chunks == 0 and index.active_failed_chunks == 0 and
      index.active_pending_chunks == 0 and
      chunks != [] and
      Enum.all?(chunks, fn chunk ->
        chunk.embedding_status == "ready" and chunk.embedding_model == runtime.model and
          chunk.embedding_dimensions == 384 and not is_nil(chunk.embedding) and
          length(Pgvector.to_list(chunk.embedding)) == 384
      end)
  end
end
