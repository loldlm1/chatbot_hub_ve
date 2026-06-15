defmodule AgenticAssistantPlatformVe.AdminOperations.WorkflowStateAudit do
  @moduledoc """
  Tenant-scoped read model for compact workflow-state audit snapshots.
  """

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshot
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @state_keys ~w(
    state_version
    workflow_contract
    phase_index
    state_hash
    planner_stage
    next_planner_stage
    planner_attempts_used
    planner_attempts_remaining
    max_planner_attempts
    tool_rounds_used
    tool_rounds_remaining
    max_tool_rounds
    tool_round_limit_reached
    allowed_next_actions
    evidence_status
  )

  @planner_keys ~w(
    turn_action
    catalog_intent
    normalized_query
    tool_objective
    evidence_gap
    planner_stage_echo
    tool_activity_text
    evidence_judgement
    query_revision
    evidence_fit_reason
    needs_clarification
    recommended_final_effort
  )

  @tool_progress_keys ~w(
    round_index
    evidence_status
    server_retrieval_status
    tools_called
    queries
    query_history
    latest_query_change
    candidate_count
    matched_count
    filtered_count
    failed_tool_count
    limitations
    tool_round_limit_reached
    tool_loop_conclusion
  )

  @tool_chain_summary_keys ~w(
    evidence_status
    server_retrieval_status
    candidate_count
    matched_count
    filtered_count
    failed_tool_count
    limitations
  )

  @terminal_keys ~w(
    terminal_reason
    answer_source
    card_mode
    selected_product_count
    final_attempt_id
    evidence_status
  )

  @chain_keys ~w(
    phase
    phase_index
    status
    planner_stage
    turn_action
    normalized_query
    tool_activity_text
    evidence_judgement
    round_index
    evidence_status
    next_planner_stage
    candidate_count
    failed_tool_count
    terminal_reason
    card_mode
    selected_product_count
    attempt_id
    contract_failure
  )

  def list_for_turn(%Scope{} = scope, turn) do
    scope
    |> WorkflowStateSnapshots.list_for_turn(turn)
    |> Enum.map(&safe_snapshot/1)
  end

  def list_for_attempts(%Scope{} = scope, attempt_ids) do
    scope
    |> WorkflowStateSnapshots.list_for_attempts(attempt_ids)
    |> Enum.map(&safe_snapshot/1)
  end

  def safe_snapshot(%WorkflowStateSnapshot{} = snapshot) do
    payload = snapshot.snapshot || %{}
    metadata = snapshot.metadata || %{}
    planner = map_value(payload, "last_planner_decision")
    tool_progress = list_value(payload, "tool_progress")
    latest_tool_progress = List.last(tool_progress) || %{}
    tool_chain_summary = map_value(payload, "tool_chain_summary")
    terminal = map_value(payload, "terminal")
    chain = list_value(payload, "compact_chain")
    chain_event = matching_chain_event(chain, snapshot)

    %{
      id: snapshot.id,
      phase: snapshot.phase,
      phase_index: snapshot.phase_index,
      state_version: snapshot.state_version,
      state_hash: snapshot.state_hash,
      state_hash_short: short_hash(snapshot.state_hash),
      workflow_contract:
        first_present([value(payload, "workflow_contract"), value(metadata, "workflow_contract")]),
      planner_stage:
        first_present([
          value(payload, "planner_stage"),
          value(planner, "planner_stage_echo"),
          value(chain_event, "planner_stage")
        ]),
      next_planner_stage: value(payload, "next_planner_stage"),
      planner_attempts_used: value(payload, "planner_attempts_used"),
      planner_attempts_remaining: value(payload, "planner_attempts_remaining"),
      max_planner_attempts: value(payload, "max_planner_attempts"),
      llm_attempt_id: snapshot.llm_attempt_id,
      chat_turn_workflow_step_id: snapshot.chat_turn_workflow_step_id,
      action: first_present([value(planner, "turn_action"), value(chain_event, "turn_action")]),
      evidence_judgement:
        first_present([
          value(planner, "evidence_judgement"),
          value(chain_event, "evidence_judgement")
        ]),
      query_revision: query_revision(planner),
      evidence_fit_reason: value(planner, "evidence_fit_reason"),
      round_index:
        first_present([
          value(latest_tool_progress, "round_index"),
          value(chain_event, "round_index")
        ]),
      tool_rounds_used:
        first_present([value(payload, "tool_rounds_used"), value(metadata, "tool_rounds_used")]),
      tool_round_limit_reached:
        first_present([
          value(payload, "tool_round_limit_reached"),
          value(latest_tool_progress, "tool_round_limit_reached"),
          value(metadata, "tool_round_limit_reached")
        ]),
      evidence_status:
        first_present([
          value(latest_tool_progress, "evidence_status"),
          value(terminal, "evidence_status"),
          value(chain_event, "evidence_status"),
          value(payload, "evidence_status")
        ]),
      server_retrieval_status:
        first_present([
          value(latest_tool_progress, "server_retrieval_status"),
          value(tool_chain_summary, "server_retrieval_status")
        ]),
      candidate_count:
        first_present([
          value(latest_tool_progress, "candidate_count"),
          value(tool_chain_summary, "candidate_count"),
          value(chain_event, "candidate_count")
        ]),
      matched_count:
        first_present([
          value(latest_tool_progress, "matched_count"),
          value(tool_chain_summary, "matched_count")
        ]),
      filtered_count:
        first_present([
          value(latest_tool_progress, "filtered_count"),
          value(tool_chain_summary, "filtered_count")
        ]),
      failed_tool_count:
        first_present([
          value(latest_tool_progress, "failed_tool_count"),
          value(tool_chain_summary, "failed_tool_count"),
          value(chain_event, "failed_tool_count")
        ]),
      limitations: limitations(tool_progress, tool_chain_summary),
      terminal_reason:
        first_present([value(terminal, "terminal_reason"), value(chain_event, "terminal_reason")]),
      inserted_at: snapshot.inserted_at,
      details: details(payload, planner, tool_progress, tool_chain_summary, terminal, chain)
    }
  end

  defp details(payload, planner, tool_progress, tool_chain_summary, terminal, chain) do
    %{
      "state" => take_present(payload, @state_keys),
      "planner" => take_present(planner, @planner_keys),
      "tool_progress" => Enum.map(tool_progress, &take_present(&1, @tool_progress_keys)),
      "tool_chain_summary" => take_present(tool_chain_summary, @tool_chain_summary_keys),
      "terminal" => take_present(terminal, @terminal_keys),
      "compact_chain" => Enum.map(chain, &take_present(&1, @chain_keys))
    }
    |> reject_empty_values()
    |> JSONSanitizer.sanitize()
  end

  defp matching_chain_event(chain, %WorkflowStateSnapshot{} = snapshot) do
    Enum.find(chain, %{}, fn event ->
      value(event, "phase") == snapshot.phase and
        value(event, "phase_index") == snapshot.phase_index
    end)
  end

  defp limitations(tool_progress, tool_chain_summary) do
    tool_progress_limitations =
      tool_progress
      |> Enum.flat_map(fn progress -> string_list_value(progress, "limitations") end)

    (tool_progress_limitations ++ string_list_value(tool_chain_summary, "limitations"))
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.slice(&1, 0, 240))
    |> Enum.uniq()
    |> Enum.take(6)
  end

  defp query_revision(planner) when is_map(planner) do
    case value(planner, "query_revision") do
      %{} = revision ->
        revision
        |> take_present(["reason", "revised_query"])
        |> reject_empty_values()

      _revision ->
        nil
    end
  end

  defp take_present(map, keys) when is_map(map) do
    keys
    |> Map.new(fn key -> {key, value(map, key)} end)
    |> reject_empty_values()
  end

  defp take_present(_value, _keys), do: %{}

  defp first_present(values) do
    Enum.find(values, fn value -> not empty?(value) end)
  end

  defp map_value(map, key) when is_map(map) do
    case value(map, key) do
      value when is_map(value) -> value
      _other -> %{}
    end
  end

  defp map_value(_map, _key), do: %{}

  defp list_value(map, key) when is_map(map) do
    case value(map, key) do
      value when is_list(value) -> Enum.filter(value, &is_map/1)
      _other -> []
    end
  end

  defp list_value(_map, _key), do: []

  defp string_list_value(map, key) when is_map(map) do
    case value(map, key) do
      value when is_list(value) -> value
      value when is_binary(value) -> [value]
      _other -> []
    end
  end

  defp string_list_value(_map, _key), do: []

  defp value(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} ->
        value

      :error ->
        atom_value(map, key)
    end
  end

  defp value(_map, _key), do: nil

  defp atom_value(map, key) do
    atom_key = String.to_existing_atom(key)

    case Map.fetch(map, atom_key) do
      {:ok, value} -> value
      :error -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp short_hash(hash) when is_binary(hash), do: String.slice(hash, 0, 12)
  defp short_hash(_hash), do: nil

  defp reject_empty_values(map) do
    map
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp empty?(nil), do: true
  defp empty?(""), do: true
  defp empty?([]), do: true
  defp empty?(%{}), do: true
  defp empty?(_value), do: false
end
