defmodule AgenticAssistantPlatformVe.Chat.PromptLayerRegistryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.PromptSpec
  alias AgenticAssistantPlatformVe.Chat.Prompts.Contracts

  @fixture_path "test/support/fixtures/prompt_layers/phase_50_layers.json"

  test "registry covers every layer in the sprint 1 inventory fixture" do
    fixture_layers = fixture_layers()
    registry_specs = PromptLayerRegistry.all()

    assert Enum.map(registry_specs, & &1.id) |> Enum.sort() ==
             Enum.map(fixture_layers, & &1["id"]) |> Enum.sort()

    fixture_by_id = Map.new(fixture_layers, &{&1["id"], &1})

    Enum.each(registry_specs, fn spec ->
      fixture = Map.fetch!(fixture_by_id, spec.id)

      assert spec.version == PromptLayerRegistry.version()
      assert spec.owner == fixture["owner"]
      assert Atom.to_string(spec.phase) == fixture["phase"]
      assert Atom.to_string(spec.role) == fixture["role"]
      assert Atom.to_string(spec.format) == fixture["format"]
      assert Atom.to_string(spec.tier) == fixture["tier"]
      assert Atom.to_string(spec.determinism) == fixture["determinism"]
      assert Atom.to_string(spec.persistence_policy) == fixture["persistence_policy"]
      assert spec.current_layer == fixture["current_layer"]
    end)
  end

  test "registry answers layers allowed for a phase" do
    planner_ids =
      :planner
      |> PromptLayerRegistry.allowed_for_phase()
      |> Enum.map(& &1.id)

    assert "planner_contract_initial" in planner_ids
    assert "assistant_voice" in planner_ids
    assert "planner_tenant_context" in planner_ids
    assert "runtime_capability_manifest" in planner_ids
    assert "planner_grounding" in planner_ids
    assert "planner_json_output" in planner_ids
    refute "final_answer_contract" in planner_ids

    final_answer_ids =
      "final-answer"
      |> PromptLayerRegistry.allowed_for_phase()
      |> Enum.map(& &1.id)

    assert "final_answer_contract" in final_answer_ids
    assert "final_answer_tenant_expertise" in final_answer_ids
    assert "runtime_capability_manifest" in final_answer_ids
    assert "rag_or_tool_evidence" in final_answer_ids
    assert "workflow_state" in final_answer_ids
    assert "final_answer_json_output" in final_answer_ids
    refute "planner_contract_initial" in final_answer_ids
  end

  test "registry resolves current layer names with phase-specific variants" do
    assert {:ok, planner} = PromptLayerRegistry.for_current_layer("planner_contract", :planner)
    assert planner.id == "planner_contract_initial"

    assert {:ok, after_tools} =
             PromptLayerRegistry.for_current_layer("planner_contract", :planner_after_tools)

    assert after_tools.id == "planner_contract_after_tools"

    assert {:ok, terminal} =
             PromptLayerRegistry.for_current_layer("planner_contract", :terminal_decision)

    assert terminal.id == "planner_contract_terminal_decision"

    assert PromptLayerRegistry.by_current_layer("planner_contract") |> length() == 3
    assert PromptLayerRegistry.for_current_layer("missing", :planner) == {:error, :not_found}
  end

  test "registry marks stable deterministic layers as prompt-cache candidates" do
    cache_candidates = PromptLayerRegistry.cache_candidates()

    assert Enum.all?(cache_candidates, &match?(%PromptSpec{tier: :stable}, &1))
    assert Enum.all?(cache_candidates, & &1.cache_candidate?)

    candidate_ids = Enum.map(cache_candidates, & &1.id)
    assert "planner_contract_initial" in candidate_ids
    assert "final_answer_contract" in candidate_ids
    assert "assistant_voice" in candidate_ids
    refute "runtime_capability_manifest" in candidate_ids
    refute "workflow_state" in candidate_ids
    refute "planner_json_output" in candidate_ids
  end

  test "registry specs carry explicit language metadata" do
    Enum.each(PromptLayerRegistry.all(), fn spec ->
      assert Map.take(spec.language_metadata, [
               "contract_language",
               "schema_field_language",
               "shopper_visible_language",
               "xml_tag_language"
             ]) == spec.language_metadata

      assert spec.language_metadata["contract_language"] != ""
      assert spec.language_metadata["schema_field_language"] == "en"

      assert spec.language_metadata["shopper_visible_language"] in [
               "es",
               "not_applicable"
             ]
    end)

    assert PromptLayerRegistry.get!("final_answer_contract").language_metadata[
             "shopper_visible_language"
           ] == "es"

    assert PromptLayerRegistry.get!("planner_json_output").language_metadata[
             "contract_language"
           ] == "en"
  end

  test "final visible answer contract keeps Spanish shopper policy and no internal jargon" do
    contract = Contracts.final_answer()

    assert contract =~ "espanol"
    assert contract =~ "texto plano"
    assert contract =~ "No inventes"

    for forbidden <- [
          "XML",
          "JSON",
          "schema",
          "tool",
          "herramienta",
          "provider",
          "proveedor",
          "razonamiento",
          "SKU",
          "external_id",
          "answer_text",
          "selected_products"
        ] do
      refute contract =~ forbidden
    end
  end

  defp fixture_layers do
    @fixture_path
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("layers")
  end
end
