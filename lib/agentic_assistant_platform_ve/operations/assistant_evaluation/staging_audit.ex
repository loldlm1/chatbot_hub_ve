defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.StagingAudit do
  @moduledoc false

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.AttemptRuntimeDiagnostics
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Widget.Settings

  def baseline(%Scope{} = scope, %Settings{} = settings, opts \\ []) do
    origin = Keyword.get(opts, :origin)
    latest_session_limit = Keyword.get(opts, :latest_session_limit, 5)
    products = Catalog.list_products(scope, catalog_status: "active")
    profile = Tenants.get_assistant_profile(scope)

    %{
      tenant_public_id: scope.tenant_public_id,
      origin: origin,
      widget_runtime: widget_runtime(settings),
      assistant_profile: assistant_profile_summary(profile),
      catalog: catalog_summary(products),
      latest_sessions: latest_sessions(scope, origin, latest_session_limit)
    }
  end

  defp widget_runtime(%Settings{} = settings) do
    %{
      response_mode: settings.llm_mode,
      workflow_contract: settings.workflow_contract,
      route_order: settings.live_llm_routes || [],
      context_budget: settings.prompt_budget_mode || "app_default",
      daily_attempt_limit: settings.live_llm_daily_attempt_limit
    }
  end

  defp assistant_profile_summary(%AssistantProfile{} = profile) do
    %{
      enabled: profile.enabled,
      label: profile.store_domain,
      profile_hash: profile_hash(profile),
      warning_candidate_count:
        [
          profile.customer_segments,
          profile.jobs_to_be_done,
          profile.language_guidance,
          profile.selection_dimensions,
          profile.disambiguation_policy,
          profile.niche_boundaries
        ]
        |> List.flatten()
        |> Enum.reject(&is_nil/1)
        |> length()
    }
  end

  defp assistant_profile_summary(_profile) do
    %{enabled: false, label: nil, profile_hash: nil, warning_candidate_count: 0}
  end

  defp profile_hash(%AssistantProfile{} = profile) do
    %{
      enabled: profile.enabled,
      store_domain: profile.store_domain,
      customer_segments: profile.customer_segments,
      jobs_to_be_done: profile.jobs_to_be_done,
      language_guidance: profile.language_guidance,
      selection_dimensions: profile.selection_dimensions,
      disambiguation_policy: profile.disambiguation_policy,
      niche_boundaries: profile.niche_boundaries
    }
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> String.slice(0, 16)
  end

  defp catalog_summary(products) do
    %{
      active_product_count: length(products),
      category_top: top_values(products, :categories),
      currency_distribution: count_values(products, :currency),
      price_coverage: price_coverage(products),
      reference_price_coverage: reference_price_coverage(products)
    }
  end

  defp top_values(products, field) do
    products
    |> Enum.flat_map(fn product ->
      product
      |> Map.get(field, [])
      |> List.wrap()
    end)
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {value, count} -> {-count, value} end)
    |> Enum.take(10)
    |> Map.new()
  end

  defp count_values(products, field) do
    products
    |> Enum.map(&Map.get(&1, field))
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.frequencies()
  end

  defp price_coverage(products) do
    priced = Enum.count(products, &(not is_nil(&1.price_min) or not is_nil(&1.price_max)))
    %{priced: priced, missing: max(length(products) - priced, 0)}
  end

  defp reference_price_coverage(products) do
    priced =
      Enum.count(products, fn product ->
        ref = get_in(product.metadata || %{}, ["price_reference"]) || %{}
        present?(ref["reference_price_min"]) or present?(ref["reference_price_max"])
      end)

    %{priced: priced, missing: max(length(products) - priced, 0)}
  end

  defp latest_sessions(%Scope{} = scope, origin, limit) do
    Session
    |> where([session], session.tenant_id == ^scope.tenant_id)
    |> maybe_filter_origin(origin)
    |> order_by([session], desc: session.last_seen_at, desc: session.id)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&safe_session_row(scope, &1))
  end

  defp maybe_filter_origin(query, origin) when is_binary(origin) and origin != "" do
    where(query, [session], session.origin == ^origin)
  end

  defp maybe_filter_origin(query, _origin), do: query

  defp safe_session_row(%Scope{} = scope, %Session{} = session) do
    %{
      session_id: session.public_id,
      status: session.status,
      origin: session.origin,
      assistant_evaluation: get_in(session.metadata || %{}, ["assistant_evaluation"]) == true,
      turn_count: count_turns(scope, session),
      provider_request_count: count_attempts(scope, session),
      agent_memory_reasoning_attempt_count: count_memory_reasoning_attempts(scope, session),
      agent_memory_attempt_runtime:
        session
        |> latest_memory_reasoning_attempts(scope)
        |> AttemptRuntimeDiagnostics.build(),
      last_seen_at: session.last_seen_at,
      inserted_at: session.inserted_at
    }
  end

  defp count_turns(%Scope{} = scope, %Session{} = session) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id)
    |> where([turn], turn.chat_session_id == ^session.id)
    |> Repo.aggregate(:count, :id)
  end

  defp count_attempts(%Scope{} = scope, %Session{} = session) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.chat_session_id == ^session.id)
    |> Repo.aggregate(:count, :id)
  end

  defp count_memory_reasoning_attempts(%Scope{} = scope, %Session{} = session) do
    ReasoningAttempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.chat_session_id == ^session.id)
    |> Repo.aggregate(:count, :id)
  end

  defp latest_memory_reasoning_attempts(%Session{} = session, %Scope{} = scope) do
    ReasoningAttempt
    |> join(:inner, [attempt], memory_session in MemorySession,
      on: memory_session.id == attempt.agent_memory_session_id
    )
    |> where([attempt, memory_session], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt, memory_session], memory_session.tenant_id == ^scope.tenant_id)
    |> where([attempt, memory_session], memory_session.chat_session_id == ^session.id)
    |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
    |> limit(10)
    |> Repo.all()
    |> Enum.reverse()
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
