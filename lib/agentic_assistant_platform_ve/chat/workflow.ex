defmodule AgenticAssistantPlatformVe.Chat.Workflow do
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  @canonical_contract "planned_tool_answer"
  @contracts [@canonical_contract]
  @planned_tool_answer_max_provider_requests 7
  @legacy_profile_to_contract %{
    "demo" => @canonical_contract,
    "live_basic" => @canonical_contract,
    "live_production_like" => @canonical_contract,
    "live_agentic" => @canonical_contract
  }

  def contracts, do: @contracts
  def valid?(contract), do: contract in @contracts
  def normalize_contract("planned_tool_answer"), do: @canonical_contract
  def normalize_contract("planned_answer"), do: @canonical_contract
  def normalize_contract(_contract), do: @canonical_contract

  def from_legacy_profile(profile),
    do: Map.get(@legacy_profile_to_contract, profile, @canonical_contract)

  def legacy_profile("planned_tool_answer"), do: "live_production_like"
  def legacy_profile("planned_answer"), do: "live_production_like"
  def legacy_profile(_contract), do: "live_production_like"

  def planner?("planned_tool_answer"), do: true
  def planner?(_contract), do: false

  def tool_phase?("planned_tool_answer"), do: true
  def tool_phase?(_contract), do: false

  @doc """
  Returns the conservative per-turn provider-call ceiling for a workflow.

  The planned workflow can use up to three planner decisions, three native tool
  rounds, and one final-answer request before transport-level route/retry
  multipliers are applied.
  """
  def max_provider_requests_per_turn("planned_tool_answer"),
    do: @planned_tool_answer_max_provider_requests

  def max_provider_requests_per_turn(_contract),
    do: @planned_tool_answer_max_provider_requests

  def summary("planned_tool_answer"),
    do: %{planner: true, reasoning: "planner bounded", tools: true}

  def summary(_contract), do: summary(@canonical_contract)

  def chat_response_attrs(mode, contract, route_ids, opts \\ [])

  def chat_response_attrs("demo", _contract, _route_ids, _opts) do
    [
      model: "fake:test",
      workflow_contract: @canonical_contract,
      llm_opts: [provider: :fake, workflow_contract: @canonical_contract]
    ]
  end

  def chat_response_attrs(_mode, contract, route_ids, opts) do
    contract = normalize_contract(contract)
    route_ids = RouteCatalog.normalize_route_ids(route_ids)

    case RouteCatalog.first_route_attrs(route_ids,
           daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit),
           openrouter_provider_strategy: Keyword.get(opts, :openrouter_provider_strategy)
         ) do
      {:ok, %{model: model, llm_opts: llm_opts}} ->
        [
          model: model,
          workflow_contract: contract,
          llm_opts:
            llm_opts
            |> Keyword.put(:workflow_contract, contract)
            |> Keyword.put(:route_ids, route_ids)
            |> Keyword.put(
              :openrouter_provider_strategy,
              Keyword.get(opts, :openrouter_provider_strategy)
            )
            |> Keyword.put(
              :llm_response_retry_budget,
              Keyword.get(opts, :llm_response_retry_budget, 1)
            )
            |> maybe_enable_native_tool_orchestration(opts)
        ]

      {:error, _error} ->
        chat_response_attrs("demo", contract, route_ids, opts)
    end
  end

  defp maybe_enable_native_tool_orchestration(llm_opts, opts) do
    if Keyword.get(llm_opts, :provider) == :openrouter and
         not String.ends_with?(to_string(Keyword.get(llm_opts, :model)), ":free") and
         native_tool_rounds(opts) > 0 do
      llm_opts
      |> Keyword.put(:native_tool_orchestration, true)
      |> Keyword.put(:max_native_tool_rounds, native_tool_rounds(opts))
    else
      llm_opts
    end
  end

  defp native_tool_rounds(opts) do
    opts
    |> Keyword.get(:max_native_tool_rounds, 3)
    |> case do
      value when is_integer(value) -> value |> max(0) |> min(3)
      _value -> 3
    end
  end
end
