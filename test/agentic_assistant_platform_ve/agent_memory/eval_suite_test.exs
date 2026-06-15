defmodule AgenticAssistantPlatformVe.AgentMemory.Evals.EvalSuiteTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Baseline
  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture

  @fixture_path "test/support/fixtures/agent_memory/phase_48_eval_cases.json"
  @minimum_case_count 20
  @phases ~w(planner tool_orchestrator final_answer)
  @required_categories ~w(
    anaphora
    context_budget_pressure
    contradiction
    ecommerce_support
    long_session
    negative_finding
    stale_memory
    topic_change
  )
  @allowed_context_layers ~w(
    assistant_commitments
    catalog_candidates
    contradictions
    current_state
    negative_findings
    peer_card
    policy_facts
    prior_topics
    recent_transcript
    relevant_conclusions
    session_summary
    stale_memory
  )
  @objective_expectation_keys ~w(
    accepted_topic_change
    baseline_memory_snapshot
    baseline_summary_snapshot
    budget_pressure
    commitments
    contradictions
    expected_omissions
    known_failure_labels
    live_fact_refresh_required
    negative_findings
    peer_card_entries
    policy_facts
    prior_topics
    product_constraints
    ranking_request
    rejected_memory_patches
    required_clarification
    summary_assertions
  )

  test "fixture suite is broad, deterministic, and fake-provider only" do
    fixture = Fixture.load_file!(@fixture_path)
    cases = fixture["cases"]

    assert fixture["provider_mode"] == "fake_provider_only"
    assert length(cases) >= @minimum_case_count

    case_ids = Enum.map(cases, & &1["id"])
    assert Enum.uniq(case_ids) == case_ids

    categories = MapSet.new(cases, & &1["category"])

    for category <- @required_categories do
      assert MapSet.member?(categories, category), "missing eval category #{category}"
    end
  end

  test "each case defines objective memory or context expectations" do
    fixture = Fixture.load_file!(@fixture_path)

    for eval_case <- fixture["cases"] do
      expectations = eval_case["expectations"]
      layers = expectations["context_layers"]

      assert String.length(expectations["current_intent"]) >= 12,
             "#{eval_case["id"]} must define a specific current_intent"

      assert Enum.uniq(layers) == layers, "#{eval_case["id"]} has duplicate context layers"

      for layer <- layers do
        assert layer in @allowed_context_layers,
               "#{eval_case["id"]} uses unsupported context layer #{inspect(layer)}"
      end

      assert has_objective_expectation?(expectations),
             "#{eval_case["id"]} must define at least one objective expected output"

      assert strictly_increasing_sequences?(eval_case["messages"]),
             "#{eval_case["id"]} message sequences must be strictly increasing"

      refute unsafe_fixture_text?(eval_case["messages"]),
             "#{eval_case["id"]} fixture messages must stay redacted and credential-free"
    end
  end

  test "baseline manifests can be built for every case and LLM attempt phase" do
    fixture = Fixture.load_file!(@fixture_path)

    for eval_case <- fixture["cases"], phase <- @phases do
      manifest = Baseline.build_prompt_manifest(eval_case, phase)

      assert manifest["case_id"] == eval_case["id"]
      assert manifest["phase"] == phase
      assert manifest["metadata"]["fixture_category"] == eval_case["category"]
      assert manifest["recall"]["enabled"] == false
      assert manifest["recall"]["strategy"] == "phase_48_baseline_fixture"
      assert manifest["input_token_estimate"] > 0
      assert Map.has_key?(manifest["source_tokens"], "recent_transcript")

      assert Enum.all?(manifest["layers"], &(&1["token_estimate"] > 0))
      assert transcript_range_valid?(manifest["transcript_range"])
    end
  end

  test "historical plumbing topic-drift regression remains represented" do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "historical_plumbing_manual_qa_regression")

    assert "manual_plumbing_topic_drift" in get_in(eval_case, [
             "expectations",
             "known_failure_labels"
           ])

    assert "planner_topic_drift" in get_in(eval_case, ["expectations", "known_failure_labels"])

    assert get_in(eval_case, ["expectations", "commitments", Access.at(0), "items"]) == [
             "teflon",
             "manguera flexible",
             "sifon",
             "llave de paso"
           ]

    assert get_in(eval_case, ["expectations", "prior_topics", Access.at(0), "status"]) ==
             "explicitly_discarded"
  end

  defp has_objective_expectation?(expectations) do
    Enum.any?(@objective_expectation_keys, &Map.has_key?(expectations, &1))
  end

  defp strictly_increasing_sequences?(messages) do
    sequences = Enum.map(messages, & &1["sequence"])
    Enum.sort(sequences) == sequences and Enum.uniq(sequences) == sequences
  end

  defp unsafe_fixture_text?(messages) do
    Enum.any?(messages, fn message ->
      Regex.match?(
        ~r/(authorization|bearer\s+[a-z0-9._-]+|api[_-]?key|secret|sk-[a-z0-9])/i,
        message["content_redacted"]
      )
    end)
  end

  defp transcript_range_valid?(%{
         "start_sequence" => start_sequence,
         "end_sequence" => end_sequence
       }) do
    is_integer(start_sequence) and is_integer(end_sequence) and start_sequence <= end_sequence
  end

  defp transcript_range_valid?(_range), do: false
end
