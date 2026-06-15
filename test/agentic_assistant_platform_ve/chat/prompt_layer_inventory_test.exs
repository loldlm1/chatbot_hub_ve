defmodule AgenticAssistantPlatformVe.Chat.PromptLayerInventoryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState

  @fixture_path "test/support/fixtures/prompt_layers/phase_50_layers.json"
  @required_keys ~w(id current_layer owner phase role format tier determinism persistence_policy)
  @allowed_roles ~w(system user assistant tool model mixed)
  @allowed_formats ~w(xml json_schema text markdown)
  @allowed_tiers ~w(stable context volatile model_output)
  @allowed_determinism ~w(deterministic non_deterministic)
  @allowed_persistence ~w(hash_only safe_metadata never)
  @forbidden_fixture_keys ~w(content prompt raw_text raw_prompt raw_messages raw_transcript)

  test "phase 50 fixture classifies current prompt layers without raw content" do
    fixture = prompt_layer_fixture()
    layers = fixture["layers"]

    assert fixture["version"] == "phase_50_prompt_layers_v1"
    assert length(layers) >= 25

    Enum.each(layers, fn layer ->
      assert @required_keys -- Map.keys(layer) == []
      assert layer["id"] =~ ~r/^[a-z0-9_]+$/
      assert layer["owner"] != ""
      assert layer["phase"] != ""
      assert layer["role"] in @allowed_roles
      assert layer["format"] in @allowed_formats
      assert layer["tier"] in @allowed_tiers
      assert layer["determinism"] in @allowed_determinism
      assert layer["persistence_policy"] in @allowed_persistence
      assert Enum.filter(@forbidden_fixture_keys, &Map.has_key?(layer, &1)) == []
    end)

    assert required_layer_ids() -- Enum.map(layers, & &1["id"]) == []

    assert Enum.any?(layers, &(&1["tier"] == "model_output"))

    assert Enum.all?(Enum.filter(layers, &(&1["tier"] == "model_output")), fn layer ->
             layer["determinism"] == "non_deterministic" and
               layer["persistence_policy"] in ["safe_metadata", "never"]
           end)

    refute Enum.any?(layers, &(&1["persistence_policy"] == "raw_content"))
  end

  test "representative prompt builds emit only classified current layers" do
    classified_layers =
      prompt_layer_fixture()
      |> Map.fetch!("layers")
      |> Enum.map(& &1["current_layer"])
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    emitted_layers =
      representative_prompts()
      |> Enum.flat_map(fn prompt ->
        Enum.map(prompt.messages, & &1.metadata["context_layer"])
      end)
      |> MapSet.new()

    assert MapSet.difference(emitted_layers, classified_layers) == MapSet.new()
  end

  test "fixture covers admin preview dynamic layer names" do
    classified_layers =
      prompt_layer_fixture()
      |> Map.fetch!("layers")
      |> Enum.map(& &1["current_layer"])
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    preview =
      scope_fixture()
      |> then(fn scope ->
        {:ok, profile} = AgenticAssistantPlatformVe.Tenants.get_or_create_assistant_profile(scope)
        PromptBuilder.effective_prompt_preview(profile)
      end)

    preview_layers =
      preview.dynamic_layers
      |> Enum.map(& &1.name)
      |> MapSet.new()

    assert MapSet.difference(preview_layers, classified_layers) == MapSet.new()
  end

  defp prompt_layer_fixture do
    @fixture_path
    |> File.read!()
    |> Jason.decode!()
  end

  defp required_layer_ids do
    ~w(
      planner_contract_initial
      planner_contract_after_tools
      tool_orchestrator_contract
      final_answer_contract
      final_answer_tenant_expertise
      planner_tenant_context
      runtime_capability_manifest
      rag_or_tool_evidence
      workflow_state
      planner_state
      agent_memory_summary
      agent_memory_current_state
      agent_memory_commitments
      older_context_recall
      recent_transcript
      planner_recent_transcript
      planner_json_output
      tool_orchestrator_tool_call_output
      final_answer_json_output
    )
  end

  defp representative_prompts do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    {:ok, %{message: first_message}} =
      Chat.append_user_message(scope, session, "Necesito un taladro compacto")

    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    {:ok, _summary} =
      AgentMemory.create_session_summary(scope, memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted: "El cliente compara herramientas compactas.",
        summary_token_estimate: 12,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, _assistant_message} =
      Chat.append_assistant_message(scope, session, "Puedo revisar opciones compactas.")

    {:ok, %{message: latest_message}} =
      Chat.append_user_message(scope, session, "Cual de esas opciones conviene mas?")

    planner_decision = planner_decision()
    tool_state = tool_state()

    workflow_before_tools =
      WorkflowState.new(max_native_tool_rounds: 2)
      |> WorkflowState.record_planner(planner_decision, %{attempt_id: 1})

    workflow_after_tools =
      WorkflowState.record_tool_round(workflow_before_tools, tool_state, %{
        attempt_id: 2,
        native_tool_round: 1
      })

    workflow_for_final =
      WorkflowState.record_planner(
        workflow_after_tools,
        Map.merge(planner_decision, %{
          turn_action: "final_answer",
          needs_tools: false,
          evidence_gap: "none"
        }),
        %{attempt_id: 3}
      )

    {:ok, planner_prompt} =
      PromptBuilder.build_planner(scope, session, latest_message,
        recent_messages: Chat.list_recent_messages(scope, session)
      )

    {:ok, tool_prompt} =
      PromptBuilder.build_tool_orchestrator(scope, session, latest_message,
        workflow_state: workflow_before_tools
      )

    {:ok, after_tools_prompt} =
      PromptBuilder.build_planner_with_tool_state(scope, session, latest_message,
        tool_state: tool_state,
        workflow_state: workflow_after_tools
      )

    {:ok, final_prompt} =
      PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session),
        tools_evidence: tool_state.tools_evidence,
        tool_chain_summary: tool_state.tool_chain_summary,
        tool_loop_conclusion: tool_state.tool_loop_conclusion,
        workflow_state: workflow_for_final
      )

    [planner_prompt, tool_prompt, after_tools_prompt, final_prompt]
  end

  defp planner_decision do
    %{
      turn_action: "tool_assessment",
      completion_mode: "needs_evidence",
      catalog_intent: "product_recommendation",
      normalized_query: "taladro compacto",
      tool_objective: "buscar taladros compactos",
      evidence_gap: "catalog_needed"
    }
  end

  defp tool_state do
    %{
      tool_chain_summary: %{
        "rounds" => 1,
        "tools_called" => ["search_catalog"],
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "candidate_count" => 1,
        "queries" => ["taladro compacto"]
      },
      tools_evidence: %{
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "tool_names" => ["search_catalog"],
        "candidate_count" => 1,
        "products" => [
          %{
            "title" => "Taladro compacto",
            "description_excerpt" => "Taladro compacto para concreto y madera.",
            "external_id" => "prod_phase_50_drill",
            "sku" => "SKU-PHASE-50-DRILL",
            "currency" => "USD",
            "price" => "39.00",
            "price_usd" => "USD 39.00"
          }
        ]
      },
      tool_loop_conclusion: "La evidencia recuperada sostiene recomendar el taladro.",
      tool_rounds: 1,
      tool_round_limit_reached: false
    }
  end
end
