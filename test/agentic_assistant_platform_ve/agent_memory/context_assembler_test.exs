defmodule AgenticAssistantPlatformVe.AgentMemory.ContextAssemblerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.ContextAssembler
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)

    %{
      scope: scope,
      chat_session: chat_session,
      memory_session: memory_session,
      shopper: shopper,
      assistant: assistant
    }
  end

  test "assembles AgentMemory products before recent transcript under budget", context do
    %{event: event, message: first_message} =
      append_event(context, "Necesito opciones para reparar una fuga")

    {:ok, _summary} =
      AgentMemory.create_session_summary(context.scope, context.memory_session, %{
        summary_type: "short",
        status: "current",
        content_redacted:
          "El cliente esta comparando opciones mencionadas para reparar una fuga.",
        summary_token_estimate: 18,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        source_event_id: event.id,
        level: "commitment",
        status: "accepted",
        content: "Assistant committed to compare the previously listed options.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory",
        expires_at: future()
      })

    {:ok, _peer_card} =
      AgentMemory.create_peer_card(context.scope, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        chat_session_id: context.chat_session.id,
        source_observation_id: observation.id,
        entry_type: "preference",
        status: "active",
        content: "Prefiere comparar opciones economicas siempre.",
        position: 1,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_observation_ids: [observation.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, _assistant_message} =
      Chat.append_assistant_message(
        context.scope,
        context.chat_session,
        "Lista anterior: opcion A economica y opcion B premium."
      )

    {:ok, %{message: latest_message}} =
      Chat.append_user_message(context.scope, context.chat_session, "Cual de esas es mas barata?")

    assert {:ok, result} =
             ContextAssembler.assemble(
               context.scope,
               context.chat_session,
               Chat.list_recent_messages(context.scope, context.chat_session),
               phase: :final_answer,
               prompt_budget: PromptBudget.new(target_input_tokens: 500),
               max_context_tokens: 600,
               latest_message: latest_message
             )

    layer_names = Enum.map(result.messages, & &1.metadata["context_layer"])

    assert "summary" in layer_names
    assert "peer_card" in layer_names
    assert "commitments" in layer_names
    assert "recent_transcript" in layer_names

    assert Enum.find(result.messages, &(&1.metadata["context_layer"] == "commitments")).content =~
             "previously listed options"

    assert Enum.any?(result.messages, &String.contains?(&1.content, "opcion A economica"))
    assert result.context_manifest_metadata["context_assembler"]["version"]
    assert result.context_manifest_metadata["transcript_window"]["selected_message_count"] >= 2
    assert result.source_token_counts["summary"] > 0

    assert {:ok, native} =
             AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt.messages(
               %{scope: context.scope, session: context.chat_session},
               %{user_message: latest_message}
             )

    text = Enum.map_join(native, "\n", &BeamWeaver.Core.Message.text/1)
    assert text =~ "previously listed options"

    assert Enum.count(
             native,
             &(BeamWeaver.Core.Message.text(&1) == latest_message.content_redacted)
           ) == 1
  end

  test "records deterministic omissions and keeps secrets out of layers", context do
    %{event: event, message: message} =
      append_event(context, "Mi correo ana@example.com busca una bomba token aapv_wgt_SECRET123")

    {:ok, _assistant_message} =
      Chat.append_assistant_message(
        context.scope,
        context.chat_session,
        String.duplicate("Contexto largo redactado para forzar omision. ", 25)
      )

    {:ok, _summary} =
      AgentMemory.create_session_summary(context.scope, context.memory_session, %{
        summary_type: "short",
        status: "current",
        content_redacted: "Resumen con correo ana@example.com y token aapv_wgt_SECRET123.",
        summary_token_estimate: 20,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, result} =
      ContextAssembler.assemble(
        context.scope,
        context.chat_session,
        Chat.list_recent_messages(context.scope, context.chat_session),
        phase: :final_answer,
        prompt_budget: PromptBudget.new(target_input_tokens: 80),
        max_context_tokens: 90
      )

    assert result.omissions["omitted_count"] > 0
    assert inspect(result.messages) =~ "[EMAIL]"
    assert inspect(result.messages) =~ "[TOKEN]"
    refute inspect(result.messages) =~ "ana@example.com"
    refute inspect(result.messages) =~ "aapv_wgt_SECRET123"
  end

  test "omits stale active memory when the latest turn changes topic", context do
    %{event: event, message: first_message} =
      append_event(context, "Necesito reparar una fuga en la poceta")

    {:ok, _summary} =
      AgentMemory.create_session_summary(context.scope, context.memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted: "El cliente sigue comparando reparaciones de poceta y silicon.",
        summary_token_estimate: 18,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, _observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        source_event_id: event.id,
        level: "commitment",
        status: "accepted",
        content: "Assistant committed to compare the previously listed plumbing options.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory",
        expires_at: future()
      })

    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Ya no quiero esas opciones, ahora necesito un martillo para madera"
             )

    assert {:ok, result} =
             ContextAssembler.assemble(
               context.scope,
               context.chat_session,
               Chat.list_recent_messages(context.scope, context.chat_session),
               phase: :planner,
               prompt_budget: PromptBudget.new(target_input_tokens: 500),
               max_context_tokens: 600,
               latest_message: latest_message
             )

    layer_names = Enum.map(result.messages, & &1.metadata["context_layer"])
    refute "current_state" in layer_names
    refute "commitments" in layer_names
    assert "planner_recent_transcript" in layer_names

    query_plan =
      get_in(result.context_manifest_metadata, ["context_assembler", "query_plan"])

    assert query_plan["intent"] == "topic_change"
    assert query_plan["contradiction_preference"] == "prefer_current_turn"

    omission_reasons =
      result.omissions["layers"]
      |> Enum.map(& &1["reason"])

    assert "stale_current_turn_override" in omission_reasons

    safe_manifest_dump = inspect(result.context_manifest_metadata)
    refute safe_manifest_dump =~ "poceta"
    refute safe_manifest_dump =~ "martillo"
    refute safe_manifest_dump =~ "previously listed plumbing"
  end

  test "marks compacted summaries as reference-only under latest turn authority", context do
    %{event: event, message: first_message} =
      append_event(context, "Agrega la poceta anterior al carrito cuando puedas")

    {:ok, _summary} =
      AgentMemory.create_session_summary(context.scope, context.memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted:
          "El cliente pidio agregar una poceta anterior al carrito y revisar checkout.",
        summary_token_estimate: 18,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "De esas opciones, solo recomiendame una poceta; no compres nada"
             )

    assert {:ok, result} =
             ContextAssembler.assemble(
               context.scope,
               context.chat_session,
               Chat.list_recent_messages(context.scope, context.chat_session),
               phase: :planner,
               prompt_budget: PromptBudget.new(target_input_tokens: 500),
               max_context_tokens: 600,
               latest_message: latest_message
             )

    summary_message =
      Enum.find(result.messages, &(&1.metadata["context_layer"] == "current_state"))

    assert summary_message
    assert summary_message.content =~ "Referencia de fondo solamente"
    assert summary_message.content =~ "El ultimo mensaje del cliente prevalece"
    assert summary_message.content =~ "perfil y las herramientas autorizadas"
    assert summary_message.content =~ "carrito"
    assert summary_message.metadata["authority"] == "reference_only"

    assert get_in(result.context_manifest_metadata, [
             "context_assembler",
             "authority_order"
           ]) == [
             %{
               "rank" => 1,
               "source" => "latest_user_message",
               "policy" => "authoritative_current_turn"
             },
             %{
               "rank" => 2,
               "source" => "runtime_capabilities",
               "policy" => "authoritative_current_runtime"
             },
             %{
               "rank" => 3,
               "source" => "native_profile",
               "policy" => "server_owned_profile_and_tool_grants"
             },
             %{
               "rank" => 4,
               "source" => "agent_memory",
               "policy" => "reference_only_background"
             }
           ]
  end

  test "tool orchestrator receives only minimal query-relevant memory", context do
    %{event: event, message: first_message} =
      append_event(context, "Necesito una bomba sumergible")

    {:ok, _summary} =
      AgentMemory.create_session_summary(context.scope, context.memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted: "La tarea previa trata sobre una bomba sumergible disponible.",
        summary_token_estimate: 16,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        source_event_id: event.id,
        level: "explicit",
        status: "accepted",
        content: "User prefers economical product comparisons.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory",
        expires_at: future()
      })

    {:ok, _peer_card} =
      AgentMemory.create_peer_card(context.scope, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        chat_session_id: context.chat_session.id,
        source_observation_id: observation.id,
        entry_type: "preference",
        status: "active",
        content: "Prefers economical product comparisons.",
        position: 1,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_observation_ids: [observation.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Necesito una bomba sumergible disponible"
             )

    assert {:ok, result} =
             ContextAssembler.assemble(
               context.scope,
               context.chat_session,
               [],
               phase: :tool_orchestrator,
               prompt_budget: PromptBudget.new(target_input_tokens: 500),
               max_context_tokens: 600,
               latest_message: latest_message
             )

    layer_names = Enum.map(result.messages, & &1.metadata["context_layer"])
    assert "current_state" in layer_names
    refute "peer_card" in layer_names
    refute "summary" in layer_names

    assert get_in(result.context_manifest_metadata, [
             "context_assembler",
             "query_plan",
             "memory_product_types"
           ]) == ["current_state", "relevant_conclusions", "negative_findings"]

    assert Enum.any?(
             result.omissions["layers"],
             &(&1["name"] == "peer_card" and &1["reason"] == "phase_excluded")
           )
  end

  defp append_event(context, content) do
    message = chat_message_fixture(context.scope, context.chat_session, content)

    {:ok, event} =
      AgentMemory.append_event(context.scope, context.memory_session, %{
        event_key: "context:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    %{event: event, message: message}
  end

  defp shopper_peer(scope, memory_session) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "shopper:#{memory_session.session_key}",
      peer_type: "shopper",
      display_label: "Shopper"
    })
  end

  defp assistant_peer(scope) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "assistant:default",
      peer_type: "assistant",
      display_label: "Assistant"
    })
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
