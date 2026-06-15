defmodule AgenticAssistantPlatformVe.Chat.PromptPackTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.PromptPack
  alias AgenticAssistantPlatformVe.Chat.PromptSpec
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  test "packs current prompt layers into the same role and content output" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Necesito un taladro compacto")

    assert {:ok, prompt} = PromptBuilder.build_planner(scope, session, user_message)

    layers =
      Enum.map(prompt.messages, fn message ->
        spec =
          message.metadata["context_layer"]
          |> PromptLayerRegistry.for_current_layer!(:planner)

        PromptPack.layer(spec, message.content, role: message.role)
      end)

    assert {:ok, pack} = PromptPack.build(layers, source: "prompt_pack_test")

    assert Enum.map(pack.messages, &{&1.role, &1.content}) ==
             Enum.map(prompt.messages, &{&1.role, &1.content})

    assert pack.input_hash == prompt.input_hash
    assert pack.input_message_count == prompt.input_message_count
    assert pack.input_token_estimate == PromptBudget.messages_tokens(prompt.messages)

    assert Enum.map(pack.messages, & &1.metadata["context_layer"]) == [
             "planner_contract",
             "assistant_voice",
             "runtime_capabilities",
             "latest_user_message"
           ]

    assert Enum.map(pack.messages, & &1.metadata["prompt_layer_id"]) == [
             "planner_contract_initial",
             "assistant_voice",
             "runtime_capability_manifest",
             "latest_user_message"
           ]
  end

  test "orders packed layers by prompt spec priority" do
    final_contract = PromptLayerRegistry.get!("final_answer_contract")
    assistant_voice = PromptLayerRegistry.get!("assistant_voice")

    layers = [
      PromptPack.layer(assistant_voice, "Voz del asistente"),
      PromptPack.layer(final_contract, "Contrato final")
    ]

    assert {:ok, pack} = PromptPack.build(layers)

    assert Enum.map(pack.messages, & &1.content) == ["Contrato final", "Voz del asistente"]
  end

  test "computes safe layer metadata without raw prompt content" do
    spec = PromptLayerRegistry.get!("latest_user_message")
    content = "Necesito un taladro compacto"

    assert {:ok, pack} =
             PromptPack.build([
               PromptPack.layer(spec, content)
             ])

    assert [
             %{
               "layer" => "latest_user_message",
               "layer_id" => "latest_user_message",
               "role" => "user",
               "token_estimate" => token_estimate,
               "content_sha256" => content_hash
             }
           ] = pack.layers

    assert is_integer(token_estimate)
    assert byte_size(content_hash) == 64
    refute inspect(pack.layers) =~ content
    refute Enum.any?(pack.layers, &Map.has_key?(&1, "content"))
  end

  test "computes safe tier hashes for packed prompt inputs" do
    stable = PromptLayerRegistry.get!("final_answer_contract")
    context = PromptLayerRegistry.get!("rag_or_tool_evidence")
    volatile = PromptLayerRegistry.get!("workflow_state")

    assert {:ok, pack} =
             PromptPack.build([
               PromptPack.layer(stable, "<rol_asistente>stable private</rol_asistente>"),
               PromptPack.layer(
                 context,
                 "<contexto_de_evidencia>context private</contexto_de_evidencia>"
               ),
               PromptPack.layer(volatile, "<estado_del_flujo>volatile private</estado_del_flujo>")
             ])

    assert %{
             "stable_hash" => stable_hash,
             "context_hash" => context_hash,
             "volatile_hash" => volatile_hash
           } = pack.tier_hashes

    assert byte_size(stable_hash) == 64
    assert byte_size(context_hash) == 64
    assert byte_size(volatile_hash) == 64
    refute inspect(pack.tier_hashes) =~ "private"
  end

  test "rejects model output specs and mixed specs without an explicit role" do
    model_spec = PromptLayerRegistry.get!("planner_json_output")
    mixed_spec = PromptLayerRegistry.get!("recent_transcript")

    assert {:error, :model_output_cannot_be_packed_as_prompt_input} =
             PromptPack.build([PromptPack.layer(model_spec, "{}")])

    assert {:error, :mixed_role_requires_message_role} =
             PromptPack.build([PromptPack.layer(mixed_spec, "<mensaje />")])

    assert {:ok, pack} =
             PromptPack.build([
               PromptPack.layer(mixed_spec, "<mensaje />", role: :assistant)
             ])

    assert hd(pack.messages).role == "assistant"
  end

  test "rejects invalid prompt spec combinations before packing" do
    assert {:error, {:invalid_model_output_persistence_policy, :hash_only}} =
             PromptSpec.new(%{
               id: "unsafe_model_output",
               version: "phase_50_prompt_layers_v1",
               owner: "Chat.Runtime.PlannerPhase",
               phase: :planner,
               tier: :model_output,
               role: :model,
               format: :json_schema,
               determinism: :non_deterministic,
               priority: 100,
               schema_ref: "chat.planner_decision.v1",
               persistence_policy: :hash_only
             })
  end
end
