defmodule AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState do
  @moduledoc """
  Server-owned runtime state for the planned native tool workflow.

  The model contributes only already-validated phase outputs. This module owns
  counters, allowed next actions, compact phase chains, prompt renderings, and
  sanitized snapshots.
  """

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.Chat.Runtime.ToolChainSummary

  @state_version "workflow_state_v1"
  @workflow_contract "planned_tool_answer"
  @default_max_tool_rounds 2
  @max_tool_rounds 3
  @max_planner_attempts 3
  @planner_stages ~w(initial_plan evidence_review terminal_decision)

  @max_chain_events 12
  @max_tool_progress 4
  @max_tools 8
  @max_queries 6
  @max_limitations 6
  @max_string_chars 240

  @render_character_budgets %{
    planner_initial: 120,
    tool_orchestrator: 2_400,
    planner_after_tools: 3_000,
    terminal_decision: 2_200,
    final_answer: 1_800
  }

  @forbidden_payload_keys ~w(
    arguments
    authorization
    content
    cookie
    customer_message
    full_prompt
    header
    headers
    latest_user_message
    message
    messages
    prompt
    prompts
    provider_envelope
    provider_prompt
    provider_request
    provider_response
    raw_arguments
    raw_customer_message
    raw_message
    raw_messages
    raw_prompt
    raw_tool_arguments
    raw_tool_results
    raw_transcript
    raw_user_text
    request
    response
    set_cookie
    tool_arguments
    tool_result
    tool_results
    transcript
    transcripts
    user_content
    user_message
  )

  defstruct state_version: @state_version,
            workflow_contract: @workflow_contract,
            planner_stage: "initial_plan",
            next_planner_stage: "initial_plan",
            phase_index: 0,
            planner_attempts_used: 0,
            max_planner_attempts: @max_planner_attempts,
            tool_rounds_used: 0,
            max_tool_rounds: @default_max_tool_rounds,
            allowed_next_actions: PlannerDecision.turn_actions(),
            last_planner_decision: %{},
            tool_progress: [],
            tool_chain_summary: %{},
            evidence_status: "unknown",
            terminal_state: "active",
            terminal: %{},
            compact_chain: [],
            metadata: %{}

  def new(opts) when is_list(opts) or is_map(opts) do
    opts = Map.new(opts)

    max_tool_rounds =
      normalize_max_rounds(fetch(opts, :max_tool_rounds, fetch(opts, :max_native_tool_rounds)))

    max_planner_attempts = normalize_max_planner_attempts(fetch(opts, :max_planner_attempts))
    planner_stage = normalize_planner_stage(fetch(opts, :planner_stage, "initial_plan"))

    %__MODULE__{
      workflow_contract: safe_string(fetch(opts, :workflow_contract, @workflow_contract), 80),
      planner_stage: planner_stage,
      next_planner_stage: planner_stage,
      max_planner_attempts: max_planner_attempts,
      max_tool_rounds: max_tool_rounds,
      allowed_next_actions:
        allowed_next_actions_for_planner_stage(planner_stage, %__MODULE__{
          max_tool_rounds: max_tool_rounds,
          max_planner_attempts: max_planner_attempts
        }),
      metadata:
        opts
        |> Map.take([:tenant_public_id, :session_public_id, :turn_public_id])
        |> sanitize_map(:metadata)
    }
  end

  def planner_stages, do: @planner_stages
  def initial_planner_stage, do: "initial_plan"
  def evidence_review_stage, do: "evidence_review"
  def terminal_decision_stage, do: "terminal_decision"

  def authority_policy do
    %{
      "latest_user_message" => "authoritative_current_turn",
      "runtime_capabilities" => "authoritative_current_runtime",
      "workflow_state" => "authoritative_current_workflow",
      "agent_memory" => "reference_only_background"
    }
  end

  def planner_attempts_remaining(%__MODULE__{} = state),
    do: max(state.max_planner_attempts - state.planner_attempts_used, 0)

  def tool_rounds_remaining(%__MODULE__{} = state),
    do: max(state.max_tool_rounds - state.tool_rounds_used, 0)

  def tool_round_limit_reached?(%__MODULE__{} = state),
    do: state.tool_rounds_used >= state.max_tool_rounds

  def planner_attempt_limit_reached?(%__MODULE__{} = state),
    do: state.planner_attempts_used >= state.max_planner_attempts

  def planner_stage_after_tools(%__MODULE__{} = state) do
    cond do
      tool_round_limit_reached?(state) -> terminal_decision_stage()
      planner_attempts_remaining(state) <= 1 -> terminal_decision_stage()
      true -> evidence_review_stage()
    end
  end

  def require_terminal_decision(%__MODULE__{} = state, reason \\ "server_policy") do
    reason = safe_string(reason, 80) || "server_policy"

    %{
      state
      | next_planner_stage: terminal_decision_stage(),
        allowed_next_actions:
          allowed_next_actions_for_planner_stage(terminal_decision_stage(), state),
        metadata: Map.put(state.metadata || %{}, "terminal_decision_reason", reason)
    }
  end

  def authorize_evidence_review_tool_retry(%__MODULE__{} = state, decision)
      when is_map(decision) do
    revised_query =
      decision
      |> planner_decision()
      |> get_in(["query_revision", "revised_query"])

    prior_queries = prior_tool_queries(state)

    cond do
      state.planner_stage != evidence_review_stage() ->
        {:error, "tool_retry_stage_forbidden"}

      tool_rounds_remaining(state) <= 0 ->
        {:error, "tool_round_limit_reached"}

      planner_attempts_remaining(state) < 1 ->
        {:error, "planner_attempt_limit_reached"}

      blank?(revised_query) ->
        {:error, "revised_query_required"}

      not ToolChainSummary.materially_different_query?(revised_query, prior_queries) ->
        {:error, "revised_query_not_material"}

      true ->
        {:ok,
         %{
           "revised_query" => revised_query,
           "query_change" => ToolChainSummary.query_change(revised_query, prior_queries)
         }}
    end
  end

  def allowed_next_actions_for_planner_stage(stage, %__MODULE__{} = state) do
    case normalize_planner_stage(stage) do
      "initial_plan" ->
        if tool_rounds_remaining(state) > 0 do
          ["answer_now", "needs_clarification", "tool_assessment", "capability_gap"]
        else
          ["answer_now", "needs_clarification", "capability_gap"]
        end

      "evidence_review" ->
        if tool_rounds_remaining(state) > 0 and planner_attempts_remaining(state) > 0 do
          ["final_answer", "needs_clarification", "tool_assessment", "capability_gap"]
        else
          ["final_answer", "needs_clarification", "capability_gap"]
        end

      "terminal_decision" ->
        ["final_answer", "needs_clarification", "answer_now", "capability_gap"]
    end
  end

  def allowed_next_actions_for_planner_stage(stage, _state) do
    case normalize_planner_stage(stage) do
      "initial_plan" ->
        ["answer_now", "needs_clarification", "tool_assessment", "capability_gap"]

      "evidence_review" ->
        ["final_answer", "needs_clarification", "tool_assessment", "capability_gap"]

      "terminal_decision" ->
        ["final_answer", "needs_clarification", "answer_now", "capability_gap"]
    end
  end

  def record_planner(%__MODULE__{} = state, decision, attrs \\ %{})
      when is_map(decision) and (is_map(attrs) or is_list(attrs)) do
    attrs = Map.new(attrs)
    decision = planner_decision(decision)
    status = safe_string(fetch(attrs, :status, "succeeded"), 40)

    planner_stage =
      normalize_planner_stage(fetch(attrs, :planner_stage, next_planner_stage(state)))

    planner_attempts_used = min(state.planner_attempts_used + 1, state.max_planner_attempts)
    next_planner_stage = next_planner_stage_after_planner(state, decision, planner_attempts_used)

    state
    |> bump_phase()
    |> Map.put(:planner_stage, planner_stage)
    |> Map.put(:next_planner_stage, next_planner_stage)
    |> Map.put(:planner_attempts_used, planner_attempts_used)
    |> Map.put(:last_planner_decision, decision)
    |> Map.put(
      :allowed_next_actions,
      allowed_next_actions_for_planner_stage(next_planner_stage || planner_stage, %{
        state
        | planner_attempts_used: planner_attempts_used
      })
    )
    |> append_chain(%{
      "phase" => "planner",
      "planner_stage" => planner_stage,
      "phase_index" => state.phase_index + 1,
      "status" => status,
      "planner_attempts_used" => planner_attempts_used,
      "turn_action" => decision["turn_action"],
      "normalized_query" => decision["normalized_query"],
      "tool_activity_text" => decision["tool_activity_text"],
      "evidence_judgement" => decision["evidence_judgement"],
      "capability_gap_category" => decision["capability_gap_category"],
      "attempt_id" => integer_or_nil(fetch(attrs, :attempt_id) || fetch(attrs, :llm_attempt_id)),
      "contract_failure" => safe_string(fetch(attrs, :contract_failure), 120)
    })
  end

  def record_tool_round(%__MODULE__{} = state, tool_state, attrs \\ %{})
      when is_map(tool_state) and (is_map(attrs) or is_list(attrs)) do
    attrs = Map.new(attrs)
    progress = tool_progress(tool_state, attrs, state)

    tool_rounds_used =
      min(max(progress["round_index"] || state.tool_rounds_used + 1, 0), state.max_tool_rounds)

    tool_chain_summary = progress["tool_chain_summary"] || %{}
    evidence_status = progress["evidence_status"] || state.evidence_status || "unknown"

    next_planner_stage =
      %{state | tool_rounds_used: tool_rounds_used}
      |> planner_stage_after_tools()

    state
    |> bump_phase()
    |> Map.put(:tool_rounds_used, tool_rounds_used)
    |> Map.put(:next_planner_stage, next_planner_stage)
    |> Map.put(:tool_chain_summary, tool_chain_summary)
    |> Map.put(:evidence_status, evidence_status)
    |> Map.update!(:tool_progress, fn rounds ->
      rounds
      |> Kernel.++([Map.drop(progress, ["tool_chain_summary"])])
      |> Enum.take(-@max_tool_progress)
    end)
    |> Map.put(
      :allowed_next_actions,
      allowed_next_actions_for_planner_stage(next_planner_stage, %{
        state
        | tool_rounds_used: tool_rounds_used
      })
    )
    |> append_chain(%{
      "phase" => "tool_orchestrator",
      "phase_index" => state.phase_index + 1,
      "status" => safe_string(fetch(attrs, :status, "succeeded"), 40),
      "round_index" => tool_rounds_used,
      "next_planner_stage" => next_planner_stage,
      "evidence_status" => evidence_status,
      "candidate_count" => progress["candidate_count"],
      "failed_tool_count" => progress["failed_tool_count"],
      "attempt_id" => integer_or_nil(fetch(attrs, :attempt_id) || fetch(attrs, :llm_attempt_id))
    })
  end

  def record_final_answer(%__MODULE__{} = state, final_answer, attrs \\ %{})
      when is_map(final_answer) and (is_map(attrs) or is_list(attrs)) do
    attrs = Map.new(attrs)
    terminal = terminal_state(final_answer, attrs, state)

    state
    |> bump_phase()
    |> Map.put(:next_planner_stage, nil)
    |> Map.put(:terminal_state, "completed")
    |> Map.put(:terminal, terminal)
    |> Map.put(:allowed_next_actions, [])
    |> append_chain(%{
      "phase" => "final_answer",
      "phase_index" => state.phase_index + 1,
      "status" => safe_string(fetch(attrs, :status, "succeeded"), 40),
      "terminal_reason" => terminal["terminal_reason"],
      "card_mode" => terminal["card_mode"],
      "selected_product_count" => terminal["selected_product_count"],
      "attempt_id" => terminal["final_attempt_id"]
    })
  end

  def render(:planner_initial, _state), do: ""

  def render(phase, %__MODULE__{} = state)
      when phase in [:tool_orchestrator, :planner_after_tools, :terminal_decision, :final_answer] do
    phase
    |> render_payload(state)
    |> xml_payload(render_character_budget(phase))
  end

  def render(_phase, %__MODULE__{}), do: ""

  def render_character_budget(phase), do: Map.fetch!(@render_character_budgets, phase)

  def compact_snapshot(%__MODULE__{} = state) do
    snapshot =
      %{
        "state_version" => state.state_version,
        "workflow_contract" => state.workflow_contract,
        "planner_stage" => state.planner_stage,
        "next_planner_stage" => state.next_planner_stage,
        "phase_index" => state.phase_index,
        "planner_attempts_used" => state.planner_attempts_used,
        "planner_attempts_remaining" => planner_attempts_remaining(state),
        "max_planner_attempts" => state.max_planner_attempts,
        "tool_rounds_used" => state.tool_rounds_used,
        "tool_rounds_remaining" => tool_rounds_remaining(state),
        "max_tool_rounds" => state.max_tool_rounds,
        "tool_round_limit_reached" => tool_round_limit_reached?(state),
        "allowed_next_actions" => state.allowed_next_actions,
        "last_planner_decision" => state.last_planner_decision,
        "tool_progress" => state.tool_progress,
        "tool_chain_summary" => state.tool_chain_summary,
        "evidence_status" => state.evidence_status,
        "terminal_state" => state.terminal_state,
        "terminal" => state.terminal,
        "compact_chain" => state.compact_chain
      }
      |> reject_empty()
      |> sanitize_map(:snapshot)

    Map.put(snapshot, "state_hash", state_hash(state))
  end

  def metadata(%__MODULE__{} = state) do
    %{
      "state_version" => state.state_version,
      "workflow_contract" => state.workflow_contract,
      "planner_stage" => state.planner_stage,
      "next_planner_stage" => state.next_planner_stage,
      "phase_index" => state.phase_index,
      "planner_attempts_used" => state.planner_attempts_used,
      "planner_attempts_remaining" => planner_attempts_remaining(state),
      "max_planner_attempts" => state.max_planner_attempts,
      "tool_rounds_used" => state.tool_rounds_used,
      "tool_rounds_remaining" => tool_rounds_remaining(state),
      "max_tool_rounds" => state.max_tool_rounds,
      "tool_round_limit_reached" => tool_round_limit_reached?(state),
      "allowed_next_actions" => state.allowed_next_actions,
      "state_hash" => state_hash(state)
    }
  end

  def state_hash(%__MODULE__{} = state) do
    state
    |> canonical_state()
    |> canonical_term()
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp render_payload(:tool_orchestrator, %__MODULE__{} = state) do
    %{
      "phase" => "tool_orchestrator",
      "planner_stage" => state.planner_stage,
      "state_version" => state.state_version,
      "state_hash" => state_hash(state),
      "workflow_contract" => state.workflow_contract,
      "phase_index" => state.phase_index,
      "planner_objective" =>
        state.last_planner_decision
        |> Map.take([
          "turn_action",
          "catalog_intent",
          "normalized_query",
          "tool_objective",
          "evidence_gap",
          "evidence_judgement",
          "query_revision",
          "evidence_fit_reason"
        ])
        |> reject_empty(),
      "tool_rounds_used" => state.tool_rounds_used,
      "tool_rounds_remaining" => tool_rounds_remaining(state),
      "tool_round_limit_reached" => tool_round_limit_reached?(state),
      "planner_attempts_remaining" => planner_attempts_remaining(state),
      "prior_tool_progress" => state.tool_progress
    }
    |> reject_empty()
  end

  defp render_payload(:planner_after_tools, %__MODULE__{} = state) do
    planner_review_payload(state, "planner_after_tools", evidence_review_stage())
  end

  defp render_payload(:terminal_decision, %__MODULE__{} = state) do
    planner_review_payload(state, "terminal_decision", terminal_decision_stage())
  end

  defp render_payload(:final_answer, %__MODULE__{} = state) do
    %{
      "phase" => "final_answer",
      "planner_stage" => state.planner_stage,
      "state_version" => state.state_version,
      "state_hash" => state_hash(state),
      "workflow_contract" => state.workflow_contract,
      "phase_index" => state.phase_index,
      "terminal_decision" =>
        state.last_planner_decision
        |> Map.take([
          "turn_action",
          "catalog_intent",
          "normalized_query",
          "capability_gap_category"
        ])
        |> reject_empty(),
      "evidence_status" => state.evidence_status,
      "tool_chain_summary" =>
        state.tool_chain_summary
        |> Map.take([
          "rounds",
          "tools_called",
          "evidence_status",
          "candidate_count",
          "matched_count",
          "filtered_count",
          "failed_tool_count",
          "limitations"
        ])
        |> reject_empty(),
      "terminal" => state.terminal
    }
    |> reject_empty()
  end

  defp planner_review_payload(%__MODULE__{} = state, phase, planner_stage) do
    %{
      "phase" => phase,
      "planner_stage" => planner_stage,
      "state_version" => state.state_version,
      "state_hash" => state_hash(state),
      "workflow_contract" => state.workflow_contract,
      "phase_index" => state.phase_index,
      "terminal_decision_reason" => state.metadata["terminal_decision_reason"],
      "planner_attempts_used" => state.planner_attempts_used,
      "planner_attempts_remaining" => planner_attempts_remaining(state),
      "max_planner_attempts" => state.max_planner_attempts,
      "evidence_status" => state.evidence_status,
      "server_retrieval_status" => first_tool_value(state, "server_retrieval_status"),
      "candidate_count" => first_tool_value(state, "candidate_count"),
      "matched_count" => first_tool_value(state, "matched_count"),
      "filtered_count" => first_tool_value(state, "filtered_count"),
      "failed_tool_count" => first_tool_value(state, "failed_tool_count"),
      "limitations" => compact_list(first_tool_value(state, "limitations"), @max_limitations),
      "query_history" => first_tool_value(state, "query_history"),
      "latest_query_change" => first_tool_value(state, "latest_query_change"),
      "prior_planner_objective" =>
        state.last_planner_decision
        |> Map.take([
          "turn_action",
          "catalog_intent",
          "normalized_query",
          "evidence_gap",
          "capability_gap_category"
        ])
        |> reject_empty(),
      "tool_rounds_used" => state.tool_rounds_used,
      "tool_rounds_remaining" => tool_rounds_remaining(state),
      "tool_round_limit_reached" => tool_round_limit_reached?(state),
      "allowed_next_actions" => allowed_next_actions_for_planner_stage(planner_stage, state),
      "tool_progress" => state.tool_progress
    }
    |> reject_empty()
  end

  defp xml_payload(payload, budget) do
    payload = sanitize_map(payload, :render)
    xml = do_xml_payload(payload)

    if String.length(xml) <= budget do
      xml
    else
      payload
      |> Map.take([
        "phase",
        "planner_stage",
        "state_version",
        "state_hash",
        "workflow_contract",
        "phase_index",
        "tool_rounds_used",
        "tool_rounds_remaining",
        "tool_round_limit_reached",
        "planner_attempts_used",
        "planner_attempts_remaining",
        "next_planner_stage",
        "allowed_next_actions",
        "evidence_status",
        "terminal_decision_reason",
        "terminal"
      ])
      |> Map.put("truncated", true)
      |> do_xml_payload()
    end
  end

  defp do_xml_payload(payload) do
    PromptXml.render("workflow_state", payload,
      item_tags: %{
        "allowed_next_actions" => "action",
        "compact_chain" => "step",
        "limitations" => "limitation",
        "query_history" => "query",
        "tool_progress" => "tool_step",
        "tools_called" => "tool"
      }
    )
  end

  defp planner_decision(decision) do
    %{
      "turn_action" => PlannerDecision.turn_action(decision),
      "completion_mode" => safe_string(value(decision, :completion_mode), 80),
      "catalog_intent" => safe_string(value(decision, :catalog_intent), 120),
      "normalized_query" => safe_string(value(decision, :normalized_query), 180),
      "needs_tools" => boolean_or_nil(value(decision, :needs_tools)),
      "needs_clarification" => boolean_or_nil(value(decision, :needs_clarification)),
      "tool_objective" => safe_string(value(decision, :tool_objective), 240),
      "evidence_gap" => safe_string(value(decision, :evidence_gap), 80),
      "capability_gap_category" => safe_string(value(decision, :capability_gap_category), 80),
      "planner_stage_echo" => safe_string(value(decision, :planner_stage_echo), 80),
      "tool_activity_text" => safe_string(value(decision, :tool_activity_text), 140),
      "evidence_judgement" => safe_string(value(decision, :evidence_judgement), 80),
      "query_revision" => query_revision(value(decision, :query_revision)),
      "evidence_fit_reason" => safe_string(value(decision, :evidence_fit_reason), 240)
    }
    |> reject_empty()
    |> sanitize_map(:snapshot)
  end

  defp tool_progress(tool_state, attrs, state) do
    summary =
      tool_state
      |> value(:tool_chain_summary, %{})
      |> compact_tool_chain_summary()

    tools_evidence =
      tool_state
      |> value(:tools_evidence, %{})
      |> compact_tools_evidence()

    round_index =
      first_present([
        fetch(attrs, :round_index),
        fetch(attrs, :native_tool_round),
        value(tool_state, :tool_rounds),
        summary["rounds"],
        state.tool_rounds_used + 1
      ])
      |> integer_or_nil()

    evidence_status =
      first_present([
        tools_evidence["evidence_status"],
        summary["evidence_status"],
        fetch(attrs, :evidence_status)
      ])
      |> safe_string(80)

    server_retrieval_status =
      first_present([
        tools_evidence["server_retrieval_status"],
        summary["server_retrieval_status"],
        fetch(attrs, :server_retrieval_status)
      ])
      |> safe_string(80)

    %{
      "round_index" => round_index,
      "evidence_status" => evidence_status,
      "server_retrieval_status" => server_retrieval_status,
      "tools_called" =>
        compact_list(
          first_present([
            summary["tools_called"],
            tools_evidence["tool_names"],
            value(tool_state, :tool_names)
          ]),
          @max_tools
        ),
      "queries" => compact_list(summary["queries"], @max_queries),
      "query_history" => compact_query_history(summary["query_history"]),
      "latest_query_change" => compact_query_change(summary["latest_query_change"]),
      "candidate_count" =>
        integer_or_nil(
          first_present([
            tools_evidence["candidate_count"],
            summary["candidate_count"],
            value(tool_state, :candidate_count)
          ])
        ),
      "matched_count" =>
        integer_or_nil(first_present([tools_evidence["matched_count"], summary["matched_count"]])),
      "filtered_count" =>
        integer_or_nil(
          first_present([tools_evidence["filtered_count"], summary["filtered_count"]])
        ),
      "failed_tool_count" =>
        integer_or_nil(
          first_present([tools_evidence["failed_tool_count"], summary["failed_tool_count"]])
        ),
      "limitations" =>
        compact_list(
          first_present([tools_evidence["limitations"], summary["limitations"]]),
          @max_limitations
        ),
      "tool_round_limit_reached" =>
        boolean_or_nil(value(tool_state, :tool_round_limit_reached)) ||
          round_index >= state.max_tool_rounds,
      "tool_loop_conclusion" => safe_string(value(tool_state, :tool_loop_conclusion), 500),
      "tool_chain_summary" => summary
    }
    |> reject_empty()
    |> sanitize_map(:snapshot)
  end

  defp compact_tool_chain_summary(%{} = summary) do
    %{
      "rounds" => integer_or_nil(summary["rounds"]),
      "tools_called" => compact_list(summary["tools_called"], @max_tools),
      "queries" => compact_list(summary["queries"], @max_queries),
      "query_history" => compact_query_history(summary["query_history"]),
      "latest_query_change" => compact_query_change(summary["latest_query_change"]),
      "evidence_status" => safe_string(summary["evidence_status"], 80),
      "server_retrieval_status" => safe_string(summary["server_retrieval_status"], 80),
      "candidate_count" => integer_or_nil(summary["candidate_count"]),
      "matched_count" => integer_or_nil(summary["matched_count"]),
      "filtered_count" => integer_or_nil(summary["filtered_count"]),
      "retrieved_candidate_count" => integer_or_nil(summary["retrieved_candidate_count"]),
      "usable_match_count" => integer_or_nil(summary["usable_match_count"]),
      "filtered_out_count" => integer_or_nil(summary["filtered_out_count"]),
      "tool_result_count" => integer_or_nil(summary["tool_result_count"]),
      "failed_tool_count" => integer_or_nil(summary["failed_tool_count"]),
      "ranking_strategy" => safe_string(summary["ranking_strategy"], 80),
      "ranking_basis" => safe_string(summary["ranking_basis"], 120),
      "required_evidence" => compact_list(summary["required_evidence"], 6),
      "limitations" => compact_list(summary["limitations"], @max_limitations)
    }
    |> reject_empty()
  end

  defp compact_tool_chain_summary(_summary), do: %{}

  defp compact_tools_evidence(%{} = evidence) do
    evidence
    |> Map.take([
      "evidence_status",
      "server_retrieval_status",
      "tool_names",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
      "matched_count",
      "filtered_count",
      "ranking_strategy",
      "ranking_basis",
      "required_evidence",
      "limitations"
    ])
    |> sanitize_map(:snapshot)
    |> reject_empty()
  end

  defp compact_tools_evidence(_evidence), do: %{}

  defp terminal_state(final_answer, attrs, state) do
    selected_products =
      value(final_answer, :selected_products, value(final_answer, :selected_citation_keys, []))

    %{
      "terminal_reason" =>
        safe_string(fetch(attrs, :terminal_reason, infer_terminal_reason(final_answer)), 120),
      "answer_source" => safe_string(fetch(attrs, :answer_source, "final_provider"), 80),
      "card_mode" => safe_string(value(final_answer, :card_mode), 80),
      "selected_product_count" => selected_count(selected_products),
      "final_attempt_id" =>
        integer_or_nil(fetch(attrs, :attempt_id) || fetch(attrs, :llm_attempt_id)),
      "evidence_status" => state.evidence_status
    }
    |> reject_empty()
    |> sanitize_map(:snapshot)
  end

  defp infer_terminal_reason(final_answer) do
    cond do
      value(final_answer, :terminal_reason) not in [nil, ""] ->
        value(final_answer, :terminal_reason)

      value(final_answer, :card_mode) in ["recommended", "alternatives"] ->
        "answered_with_products"

      true ->
        "answered"
    end
  end

  defp selected_count(values) when is_list(values), do: length(values)
  defp selected_count(_values), do: nil

  defp bump_phase(%__MODULE__{} = state), do: %{state | phase_index: state.phase_index + 1}

  defp append_chain(%__MODULE__{} = state, event) do
    event =
      event
      |> reject_empty()
      |> sanitize_map(:snapshot)

    %{state | compact_chain: Enum.take(state.compact_chain ++ [event], -@max_chain_events)}
  end

  defp first_tool_value(%__MODULE__{} = state, key) do
    state.tool_progress
    |> Enum.reverse()
    |> Enum.find_value(fn progress -> progress[key] end)
  end

  defp sanitize_map(map, kind) when is_map(map) do
    limits =
      case kind do
        :metadata ->
          [max_string_chars: 240, max_list_items: 20, max_map_keys: 40]

        :render ->
          [max_string_chars: @max_string_chars, max_list_items: 24, max_map_keys: 80]

        _snapshot ->
          [max_string_chars: @max_string_chars, max_list_items: 40, max_map_keys: 80]
      end

    map
    |> JSONSanitizer.sanitize(limits)
    |> redact_forbidden_payload()
  end

  defp redact_forbidden_payload(%{} = map) do
    Map.new(map, fn {key, value} ->
      key = to_string(key)

      if JSONSanitizer.normalize_key(key) in @forbidden_payload_keys do
        {key, "[REDACTED]"}
      else
        {key, redact_forbidden_payload(value)}
      end
    end)
  end

  defp redact_forbidden_payload(values) when is_list(values),
    do: Enum.map(values, &redact_forbidden_payload/1)

  defp redact_forbidden_payload(value), do: value

  defp canonical_state(%__MODULE__{} = state) do
    %{
      "state_version" => state.state_version,
      "workflow_contract" => state.workflow_contract,
      "planner_stage" => state.planner_stage,
      "next_planner_stage" => state.next_planner_stage,
      "phase_index" => state.phase_index,
      "planner_attempts_used" => state.planner_attempts_used,
      "max_planner_attempts" => state.max_planner_attempts,
      "tool_rounds_used" => state.tool_rounds_used,
      "max_tool_rounds" => state.max_tool_rounds,
      "allowed_next_actions" => state.allowed_next_actions,
      "last_planner_decision" => state.last_planner_decision,
      "tool_progress" => state.tool_progress,
      "tool_chain_summary" => state.tool_chain_summary,
      "evidence_status" => state.evidence_status,
      "terminal_state" => state.terminal_state,
      "terminal" => state.terminal,
      "compact_chain" => state.compact_chain,
      "metadata" => state.metadata
    }
    |> sanitize_map(:snapshot)
    |> reject_empty()
  end

  defp canonical_term(%{} = map) do
    map
    |> Enum.map(fn {key, value} -> {to_string(key), canonical_term(value)} end)
    |> Enum.sort_by(fn {key, _value} -> key end)
  end

  defp canonical_term(values) when is_list(values), do: Enum.map(values, &canonical_term/1)
  defp canonical_term(value), do: value

  defp normalize_max_rounds(value) when is_integer(value),
    do: value |> max(0) |> min(@max_tool_rounds)

  defp normalize_max_rounds(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> normalize_max_rounds(integer)
      _other -> @default_max_tool_rounds
    end
  end

  defp normalize_max_rounds(_value), do: @default_max_tool_rounds

  defp normalize_max_planner_attempts(value) when is_integer(value),
    do: value |> max(1) |> min(@max_planner_attempts)

  defp normalize_max_planner_attempts(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> normalize_max_planner_attempts(integer)
      _other -> @max_planner_attempts
    end
  end

  defp normalize_max_planner_attempts(_value), do: @max_planner_attempts

  defp next_planner_stage_after_planner(_state, %{"turn_action" => "tool_assessment"}, _used),
    do: evidence_review_stage()

  defp next_planner_stage_after_planner(_state, %{"turn_action" => "capability_gap"}, _used),
    do: nil

  defp next_planner_stage_after_planner(_state, _decision, _used), do: nil

  defp next_planner_stage(%__MODULE__{tool_rounds_used: rounds}) when rounds > 0,
    do: "evidence_review"

  defp next_planner_stage(%__MODULE__{}), do: "initial_plan"

  defp normalize_planner_stage(stage) when stage in @planner_stages, do: stage
  defp normalize_planner_stage(_stage), do: "initial_plan"

  defp query_revision(%{} = value) do
    %{
      "reason" => safe_string(value["reason"] || value[:reason], 80),
      "revised_query" => safe_string(value["revised_query"] || value[:revised_query], 180)
    }
    |> reject_empty()
  end

  defp query_revision(_value), do: %{}

  defp compact_query_history(values) when is_list(values) do
    values
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn value ->
      %{
        "query" => safe_string(value["query"] || value[:query], 180),
        "normalized_query" =>
          safe_string(value["normalized_query"] || value[:normalized_query], 180)
      }
      |> reject_empty()
    end)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.take(@max_queries)
  end

  defp compact_query_history(_values), do: []

  defp compact_query_change(%{} = value) do
    %{
      "status" => safe_string(value["status"] || value[:status], 40),
      "normalized_query" =>
        safe_string(value["normalized_query"] || value[:normalized_query], 180),
      "compared_to" => safe_string(value["compared_to"] || value[:compared_to], 180),
      "added_terms" => compact_list(value["added_terms"] || value[:added_terms], @max_queries),
      "removed_terms" =>
        compact_list(value["removed_terms"] || value[:removed_terms], @max_queries)
    }
    |> reject_empty()
  end

  defp compact_query_change(_value), do: %{}

  defp value(map, key, default \\ nil) when is_map(map) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp fetch(map, key, default \\ nil) when is_map(map) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp first_present(values), do: Enum.find(values, &(not empty?(&1)))

  defp prior_tool_queries(%__MODULE__{} = state) do
    state.tool_progress
    |> Enum.flat_map(fn progress ->
      progress
      |> Map.get("query_history", [])
      |> List.wrap()
      |> Enum.flat_map(fn
        %{} = entry ->
          [entry["normalized_query"], entry["query"]]

        query when is_binary(query) ->
          [query]

        _entry ->
          []
      end)
    end)
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp reject_empty(map) when is_map(map) do
    map
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp empty?(value), do: value in [nil, "", [], %{}]

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: true

  defp compact_list(values, limit) when is_list(values) do
    values
    |> Enum.filter(&(is_binary(&1) or is_number(&1) or is_boolean(&1)))
    |> Enum.map(&safe_scalar/1)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.take(limit)
  end

  defp compact_list(_values, _limit), do: []

  defp safe_scalar(value) when is_binary(value),
    do: value |> String.trim() |> String.slice(0, 160)

  defp safe_scalar(value) when is_number(value) or is_boolean(value), do: value
  defp safe_scalar(_value), do: nil

  defp safe_string(nil, _max), do: nil

  defp safe_string(value, max) when is_binary(value),
    do: value |> String.trim() |> String.slice(0, max)

  defp safe_string(value, max), do: value |> to_string() |> String.slice(0, max)

  defp integer_or_nil(value) when is_integer(value), do: value

  defp integer_or_nil(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp integer_or_nil(_value), do: nil

  defp boolean_or_nil(value) when is_boolean(value), do: value
  defp boolean_or_nil(_value), do: nil
end
