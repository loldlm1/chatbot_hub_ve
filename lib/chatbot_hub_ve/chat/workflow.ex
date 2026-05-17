defmodule ChatbotHubVe.Chat.Workflow do
  alias ChatbotHubVe.LLM.RouteCatalog

  @contracts ~w(direct_answer planned_answer planned_tool_answer)
  @legacy_profile_to_contract %{
    "demo" => "direct_answer",
    "live_basic" => "direct_answer",
    "live_production_like" => "planned_answer",
    "live_agentic" => "planned_answer"
  }

  def contracts, do: @contracts
  def valid?(contract), do: contract in @contracts

  def from_legacy_profile(profile),
    do: Map.get(@legacy_profile_to_contract, profile, "direct_answer")

  def legacy_profile("direct_answer"), do: "live_basic"
  def legacy_profile("planned_answer"), do: "live_production_like"
  def legacy_profile("planned_tool_answer"), do: "live_production_like"
  def legacy_profile(_contract), do: "live_basic"

  def planner?("planned_answer"), do: true
  def planner?("planned_tool_answer"), do: true
  def planner?(_contract), do: false

  def tool_phase?("planned_answer"), do: true
  def tool_phase?("planned_tool_answer"), do: true
  def tool_phase?(_contract), do: false

  def summary("direct_answer"), do: %{planner: false, reasoning: "app policy", tools: false}

  def summary("planned_answer"),
    do: %{planner: true, reasoning: "planner bounded", tools: true}

  def summary("planned_tool_answer"),
    do: summary("planned_answer")

  def summary(_contract), do: summary("direct_answer")

  def chat_response_attrs(mode, contract, route_ids, opts \\ [])

  def chat_response_attrs("demo", _contract, _route_ids, _opts) do
    [
      model: "fake:test",
      workflow_contract: "direct_answer",
      llm_opts: [provider: :fake, workflow_contract: "direct_answer"]
    ]
  end

  def chat_response_attrs(_mode, contract, route_ids, opts) do
    contract = if valid?(contract), do: contract, else: "direct_answer"
    route_ids = RouteCatalog.normalize_route_ids(route_ids)

    case RouteCatalog.first_route_attrs(route_ids,
           daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit)
         ) do
      {:ok, %{model: model, llm_opts: llm_opts}} ->
        [
          model: model,
          workflow_contract: contract,
          llm_opts:
            llm_opts
            |> Keyword.put(:workflow_contract, contract)
            |> Keyword.put(:route_ids, route_ids)
            |> Keyword.put(:max_attempts, 1)
        ]

      {:error, _error} ->
        chat_response_attrs("demo", contract, route_ids, opts)
    end
  end
end
