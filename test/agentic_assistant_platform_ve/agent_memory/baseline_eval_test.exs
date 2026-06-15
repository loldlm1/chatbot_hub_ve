defmodule AgenticAssistantPlatformVe.AgentMemory.Evals.BaselineTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Baseline
  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture

  @fixture_path "test/support/fixtures/agent_memory/phase_48_eval_cases.json"

  test "builds a current-baseline prompt manifest shape for planner evals" do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "plumbing_follow_up_list_reference")

    manifest = Baseline.build_prompt_manifest(eval_case, "planner")

    assert manifest["case_id"] == "plumbing_follow_up_list_reference"
    assert manifest["phase"] == "planner"
    assert is_list(manifest["layers"])
    assert is_map(manifest["source_tokens"])
    assert is_integer(manifest["input_token_estimate"])
    assert manifest["input_token_estimate"] > 0
    assert manifest["recall"]["enabled"] == false
    assert manifest["metadata"]["fixture_category"] == "anaphora"

    transcript_layer = Enum.find(manifest["layers"], &(&1["name"] == "recent_transcript"))

    assert transcript_layer
    assert length(transcript_layer["messages"]) == 4
    assert manifest["transcript_range"] == %{"start_sequence" => 4, "end_sequence" => 7}
  end

  test "uses phase-specific transcript windows" do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "plumbing_follow_up_list_reference")

    planner_messages = Baseline.select_messages(eval_case["messages"], "planner")
    tool_messages = Baseline.select_messages(eval_case["messages"], "tool_orchestrator")
    final_messages = Baseline.select_messages(eval_case["messages"], "final_answer")

    assert Enum.map(planner_messages, & &1["sequence"]) == [4, 5, 6, 7]
    assert Enum.map(tool_messages, & &1["sequence"]) == [7]
    assert Enum.map(final_messages, & &1["sequence"]) == [1, 2, 3, 4, 5, 6, 7]
  end

  test "includes fixture summary snapshot when present" do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "compacted_long_session_context")

    manifest = Baseline.build_prompt_manifest(eval_case, "final_answer")

    assert manifest["summary_snapshot"] == %{
             "source_start_sequence" => 1,
             "source_end_sequence" => 4,
             "summary_type" => "short"
           }
  end
end
