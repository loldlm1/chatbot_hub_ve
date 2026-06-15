defmodule AgenticAssistantPlatformVe.AgentMemory.Evals.FixtureTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture

  @fixture_path "test/support/fixtures/agent_memory/phase_48_eval_cases.json"
  @required_case_ids ~w(
    plumbing_follow_up_list_reference
    yes_clarification_follow_up
    explicit_topic_change
    unsupported_topic_drift
    negative_catalog_finding_retention
    repeated_assistant_product_list
    contradiction_correction
    durable_preference_extraction
    stale_prior_topic_does_not_dominate
    compacted_long_session_context
    budget_pressure_omits_stale_topic
    long_session_summary_preserves_constraints
    stale_negative_finding_refresh_needed
    historical_plumbing_manual_qa_regression
  )

  test "loads the Phase 48 eval fixture suite" do
    fixture = Fixture.load_file!(@fixture_path)

    assert fixture["version"] == "phase_48_agent_memory_eval_v1"
    assert fixture["provider_mode"] == "fake_provider_only"
    assert length(fixture["cases"]) >= 20

    case_ids = MapSet.new(fixture["cases"], & &1["id"])

    for required_case_id <- @required_case_ids do
      assert MapSet.member?(case_ids, required_case_id)
    end
  end

  test "requires source-shaped messages and expected context layers" do
    fixture = Fixture.load_file!(@fixture_path)

    for eval_case <- fixture["cases"] do
      assert is_binary(eval_case["id"])
      assert is_binary(eval_case["title"])
      assert is_binary(eval_case["category"])
      assert is_list(eval_case["messages"])
      assert is_map(eval_case["expectations"])
      assert is_binary(eval_case["expectations"]["current_intent"])
      assert is_list(eval_case["expectations"]["context_layers"])

      for message <- eval_case["messages"] do
        assert is_integer(message["sequence"])
        assert message["sequence"] > 0
        assert message["role"] in ["user", "assistant", "system"]
        assert is_binary(message["content_redacted"])
        refute String.trim(message["content_redacted"]) == ""
      end
    end
  end

  test "captures the known plumbing topic-drift regression target" do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "plumbing_follow_up_list_reference")

    assert get_in(eval_case, ["expectations", "commitments", Access.at(0), "source_sequence"]) ==
             6

    assert get_in(eval_case, [
             "expectations",
             "rejected_memory_patches",
             Access.at(0),
             "reason"
           ]) == "unsupported_topic_drift"

    assert "planner_topic_drift" in get_in(eval_case, [
             "expectations",
             "known_failure_labels"
           ])
  end
end
