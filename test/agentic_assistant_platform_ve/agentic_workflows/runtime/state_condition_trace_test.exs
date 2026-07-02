defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.StateConditionTraceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace

  test "state resolves node output, validation, tool call, and workflow-state paths" do
    state =
      State.new(
        hard_limits: %{
          "max_llm_attempts_per_turn" => 7,
          "max_tool_rounds" => 3,
          "max_planner_attempts" => 3
        }
      )
      |> State.put_node_output("planner_initial", %{
        "turn_action" => "tool_assessment",
        "query_revision" => %{"reason" => "use_product_synonym"}
      })
      |> State.put_validation_status("final_answer", %{"status" => "strict_json_valid"})
      |> State.put_tool_calls("tool_orchestrator", %{"status" => "valid"})
      |> State.increment_tool_rounds()

    assert State.path_value(state, "planner_initial.output.turn_action") ==
             {:ok, "tool_assessment"}

    assert State.path_value(state, "planner_initial.output.query_revision.reason") ==
             {:ok, "use_product_synonym"}

    assert State.path_value(state, "final_answer.validation.status") ==
             {:ok, "strict_json_valid"}

    assert State.path_value(state, "tool_orchestrator.tool_calls.status") == {:ok, "valid"}
    assert State.path_value(state, "workflow_state.tool_rounds_used") == {:ok, 1}
    assert State.path_value(state, "workflow_state.tool_rounds_remaining") == {:ok, 2}
  end

  test "state drops unsafe node output instead of storing it" do
    state =
      State.new()
      |> State.put_node_output("planner_initial", %{"raw_prompt" => "private"})

    assert State.path_value(state, "planner_initial.output.raw_prompt") == {:error, :unknown_path}
  end

  test "condition evaluates supported predicates and groups" do
    state =
      State.new(hard_limits: %{"max_tool_rounds" => 3})
      |> State.put_node_output("planner_initial", %{"turn_action" => "answer_now"})

    assert Condition.evaluate(
             predicate("planner_initial.output.turn_action", "eq", "answer_now"),
             state
           ) ==
             {:ok, true}

    assert Condition.evaluate(
             predicate("planner_initial.output.turn_action", "neq", "answer_now"),
             state
           ) ==
             {:ok, false}

    assert Condition.evaluate(predicate("workflow_state.tool_rounds_remaining", "gt", 0), state) ==
             {:ok, true}

    grouped =
      Condition.from_normalized(%{
        kind: :all,
        conditions: [
          %{
            kind: :predicate,
            path: "planner_initial.output.turn_action",
            op: "eq",
            value: "answer_now"
          },
          %{kind: :predicate, path: "workflow_state.tool_rounds_remaining", op: "in", value: [3]}
        ]
      })

    assert Condition.evaluate(grouped, state) == {:ok, true}
  end

  test "condition returns safe errors for unknown paths and type mismatches" do
    state = State.new()

    assert {:error, %{code: "unknown_predicate_path"}} =
             Condition.evaluate(predicate("planner_initial.output.unknown", "eq", "x"), state)

    state = State.put_node_output(state, "planner_initial", %{"turn_action" => "answer_now"})

    assert {:error, %{code: "invalid_predicate_value"}} =
             Condition.evaluate(predicate("planner_initial.output.turn_action", "gt", 1), state)
  end

  test "trace keeps bounded safe metadata only" do
    trace =
      Trace.new(max_events: 2)
      |> Trace.add("node_enter", %{
        "workflow_key" => String.duplicate("a", 200),
        "node_id" => "planner_initial",
        "raw_prompt" => "private",
        "loop_counts" => %{"tool_rounds_used" => 1}
      })
      |> Trace.add("edge_selected", %{"edge_id" => "edge.planner_initial.fast_response"})
      |> Trace.add("terminal", %{"terminal_status" => "respond"})

    assert [%{"event" => "edge_selected"}, %{"event" => "terminal"}] = Trace.events(trace)
    refute inspect(Trace.metadata(trace)) =~ "private"
  end

  test "trace keeps safe tool authorization metadata only" do
    trace =
      Trace.new()
      |> Trace.add("node_result", %{
        "tool_grant_ref" => "grant.storefront_catalog_read_only",
        "side_effect_class" => "read_only",
        "approval_required" => false,
        "tool_authorization_status" => "authorized",
        "tool_names" => ["search_catalog"],
        "argument_hashes" => [String.duplicate("a", 64)],
        "tool_args" => %{"query" => "private"}
      })

    [event] = Trace.events(trace)
    assert event["tool_authorization_status"] == "authorized"
    assert event["tool_names"] == ["search_catalog"]
    refute inspect(Trace.metadata(trace)) =~ "private"
  end

  test "trace keeps safe context policy metadata only" do
    trace =
      Trace.new()
      |> Trace.add("node_result", %{
        "context_policy_ref" => "policy.context.storefront_context_v1",
        "memory_policy_ref" => "policy.context.storefront_context_v1",
        "retrieval_policy_ref" => "policy.context.storefront_context_v1",
        "manifest_projection_ref" => "projection.context.safe_manifest_v1",
        "memory_read_mode" => "read_only",
        "memory_write_mode" => "completed_safe_turn_only",
        "memory_write_executable" => false,
        "selected_memory_layers" => ["current_state", "summary"],
        "recent_messages_policy" => %{"source" => "redacted_recent_messages"},
        "compaction_policy" => %{"mode" => "session_summaries"},
        "retrieval_scope_mode" => "owner_derived",
        "retrieval_mode" => "hybrid",
        "retrieval_top_k" => 5,
        "organization_scope_mode" => "explicit_knowledge_scope_only",
        "allowed_tenant_count" => 2,
        "prompt_content_visibility" => "metadata_only",
        "raw_prompt" => "private"
      })

    [event] = Trace.events(trace)
    assert event["context_policy_ref"] == "policy.context.storefront_context_v1"
    assert event["memory_write_executable"] == false
    assert event["retrieval_top_k"] == 5
    assert event["allowed_tenant_count"] == 2
    refute inspect(Trace.metadata(trace)) =~ "private"
  end

  test "workflow metadata projection is bounded and drops unsafe attrs" do
    trace =
      Enum.reduce(1..30, Trace.new(), fn index, trace ->
        trace
        |> Trace.add("node_enter", %{
          "node_id" => "node_#{index}",
          "workflow_key" => "planned_tool_answer"
        })
        |> Trace.add("edge_selected", %{"edge_id" => "edge.#{index}"})
      end)
      |> Trace.add("terminal", %{
        "node_id" => "respond",
        "terminal_status" => "respond",
        "loop_counts" => %{"planner_attempts_used" => 1}
      })

    metadata =
      Trace.workflow_metadata(trace,
        workflow_version_public_id: "wfv_safe",
        compiled_hash: String.duplicate("a", 64),
        graph_hash: "Bearer unsafe-token-value",
        raw_prompt: "private prompt"
      )

    assert metadata["workflow_key"] == "planned_tool_answer"
    assert metadata["workflow_version_public_id"] == "wfv_safe"
    assert metadata["compiled_hash"] == String.duplicate("a", 64)
    assert metadata["graph_hash"] == nil
    assert length(metadata["selected_node_ids"]) == 20
    assert length(metadata["selected_edge_ids"]) == 20
    assert metadata["terminal_status"] == "respond"
    assert metadata["loop_counts"] == %{"planner_attempts_used" => 1}
    refute inspect(metadata) =~ "unsafe-token-value"
    refute inspect(metadata) =~ "private prompt"
  end

  defp predicate(path, op, value) do
    Condition.from_normalized(%{kind: :predicate, path: path, op: op, value: value})
  end
end
