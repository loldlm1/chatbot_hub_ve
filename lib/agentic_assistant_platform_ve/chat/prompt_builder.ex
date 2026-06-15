defmodule AgenticAssistantPlatformVe.Chat.PromptBuilder do
  alias AgenticAssistantPlatformVe.AgentMemory.ContextAssembler
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.ContextRecall
  alias AgenticAssistantPlatformVe.Chat.Message, as: ChatMessage
  alias AgenticAssistantPlatformVe.Chat.AssistantVoice
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.Chat.PromptPack
  alias AgenticAssistantPlatformVe.Chat.Prompts.Contracts
  alias AgenticAssistantPlatformVe.Chat.Prompts.EvidenceLayers
  alias AgenticAssistantPlatformVe.Chat.Prompts.WorkflowLayers
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.TenantExpertise
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def build(scope, session, chat_messages, opts \\ [])

  def build(%Scope{} = scope, %Session{} = session, chat_messages, opts)
      when is_list(chat_messages) do
    budget = Keyword.get(opts, :prompt_budget, PromptBudget.new())
    max_characters = Keyword.get(opts, :max_input_characters, target_character_budget(budget))

    system_message =
      tagged_message(
        :system,
        Contracts.final_answer(),
        "final_answer_contract",
        %{tenant_public_id: scope.tenant_public_id},
        :final_answer
      )

    expertise_messages =
      opts
      |> Keyword.get(:assistant_profile)
      |> build_expertise_messages()

    voice_messages = build_final_voice_messages()

    runtime_capability_messages =
      pack_layers(WorkflowLayers.runtime_capability_layers(scope, opts, :final_answer))

    fixed_messages = [
      system_message
      | voice_messages ++ expertise_messages ++ runtime_capability_messages
    ]

    fixed_characters = fixed_character_count(fixed_messages)
    remaining_after_fixed = max(max_characters - fixed_characters, 0)

    grounding_messages =
      opts
      |> EvidenceLayers.final_grounding_layers(remaining_after_fixed)
      |> pack_layers()

    extra_context_messages =
      build_recall_messages(Keyword.get(opts, :recall_context)) ++
        pack_layers(
          WorkflowLayers.workflow_state_layers(Keyword.get(opts, :workflow_state), :final_answer)
        ) ++
        grounding_messages

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, chat_messages,
        phase: :final_answer,
        prompt_budget: budget,
        max_context_tokens: character_budget_to_tokens(remaining_after_fixed),
        extra_messages: extra_context_messages
      )

    messages = [
      system_message
      | voice_messages ++
          expertise_messages ++ runtime_capability_messages ++ assembled_context.messages
    ]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: assembled_context.transcript_messages,
          recall_context: Keyword.get(opts, :recall_context),
          metadata:
            %{"prompt_kind" => "final_answer"}
            |> Map.merge(assembled_context.context_manifest_metadata)
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build(%RuntimeScope{} = scope, %Session{} = session, chat_messages, opts)
      when is_list(chat_messages) do
    budget = Keyword.get(opts, :prompt_budget, PromptBudget.new())
    max_characters = Keyword.get(opts, :max_input_characters, target_character_budget(budget))

    system_message =
      tagged_message(
        :system,
        Contracts.final_answer(),
        "final_answer_contract",
        safe_runtime_metadata(scope),
        :final_answer
      )

    voice_messages = build_final_voice_messages()

    runtime_capability_messages =
      pack_layers(WorkflowLayers.runtime_capability_layers(scope, opts, :final_answer))

    fixed_messages = [system_message | voice_messages ++ runtime_capability_messages]
    fixed_characters = fixed_character_count(fixed_messages)
    remaining_after_fixed = max(max_characters - fixed_characters, 0)

    grounding_messages =
      opts
      |> EvidenceLayers.final_grounding_layers(remaining_after_fixed)
      |> pack_layers()

    recent_messages =
      chat_messages
      |> Enum.take(-8)
      |> Enum.map(&recent_runtime_message/1)
      |> Enum.reject(&is_nil/1)

    messages =
      fixed_messages ++
        grounding_messages ++
        recent_messages

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: [],
          metadata:
            %{
              "prompt_kind" => "final_answer",
              "runtime_scope" => safe_runtime_metadata(scope),
              "agent_memory_context_read_only" => true,
              "organization_memory_write_allowed" => false
            }
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def system_prompt, do: Contracts.final_answer()

  def planner_prompt, do: planner_prompt(WorkflowState.initial_planner_stage())

  def planner_prompt(planner_stage, allowed_next_actions \\ nil) do
    planner_stage =
      if planner_stage in WorkflowState.planner_stages(),
        do: planner_stage,
        else: WorkflowState.initial_planner_stage()

    allowed_next_actions =
      case allowed_next_actions do
        actions when is_list(actions) and actions != [] ->
          actions

        _other ->
          WorkflowState.allowed_next_actions_for_planner_stage(planner_stage, nil)
      end

    Contracts.planner(planner_stage, allowed_next_actions)
  end

  def tool_orchestrator_prompt, do: Contracts.tool_orchestrator()

  def effective_prompt_preview(profile) do
    planner_expertise = TenantExpertise.planner_preview(profile)
    final_answer_expertise = TenantExpertise.preview(profile)

    %{
      context_assembler_contract:
        "AgentMemory.ContextAssembler selects summaries, peer cards, conclusions, observations, recall, grounding, workflow state, and recent transcript within the prompt token budget.",
      planner_contract: planner_prompt(),
      planner_tenant_context: planner_expertise.content,
      planner_tenant_context_size: prompt_preview_size(planner_expertise),
      final_answer_contract: Contracts.final_answer(),
      final_answer_voice_contract: AssistantVoice.final_answer(),
      final_answer_tenant_expertise: final_answer_expertise.content,
      final_answer_tenant_expertise_size: prompt_preview_size(final_answer_expertise),
      assistant_profile_warnings: final_answer_expertise.warnings,
      dynamic_layers: [
        %{
          name: "summary",
          description: "Resumen compacto redactado de la conversacion anterior."
        },
        %{
          name: "current_state",
          description: "Estado actual derivado de AgentMemory para continuidad inmediata."
        },
        %{
          name: "peer_card",
          description:
            "Tarjetas durables del shopper con preferencias, identidad e instrucciones."
        },
        %{
          name: "commitments",
          description: "Compromisos recientes aceptados que deben resolver seguimientos."
        },
        %{
          name: "relevant_conclusions",
          description: "Conclusiones aceptadas relevantes para el turno actual."
        },
        %{
          name: "contradictions",
          description: "Contradicciones aceptadas que previenen continuidad falsa."
        },
        %{
          name: "negative_findings",
          description: "Hallazgos negativos aceptados sobre busquedas o evidencia previa."
        },
        %{
          name: "older_context_recall",
          description: "Recuerdo anterior acotado cuando QA lo habilita y resulta relevante."
        },
        %{
          name: "grounding_context",
          description:
            "Evidencia de catalogo, resumen de herramientas y evaluacion semantica interna en una sola capa acotada."
        },
        %{
          name: "runtime_capabilities",
          description:
            "Manifest seguro de capacidades actuales: herramientas read-only, brechas actuales y limites de seguridad."
        },
        %{
          name: "workflow_state",
          description:
            "Estado compacto del flujo nativo: fase, hashes, rondas, objetivo, brechas y terminalidad."
        },
        %{
          name: "evidence_review_context",
          description:
            "Vista compacta para evidence_review con estado de recuperacion, historial de consultas, limitaciones y evidencia de productos."
        },
        %{
          name: "terminal_decision_context",
          description:
            "Vista compacta para terminal_decision cuando no quedan rondas legales o una solicitud de herramienta fue rechazada por el servidor."
        },
        %{
          name: "planner_grounding",
          description:
            "Productos ya visibles usados solo para resolver referencias del planificador."
        },
        %{name: "recent_transcript", description: "Mensajes recientes redactados retenidos."},
        %{
          name: "planner_recent_transcript",
          description: "Ventana reciente reducida usada por el planificador."
        },
        %{
          name: "tool_orchestrator",
          description: "Contrato compacto para herramientas nativas de OpenRouter."
        },
        %{name: "assistant_voice", description: "Voz global compacta para texto visible."},
        %{name: "planner_state", description: "Estado interno validado del planificador."}
      ]
    }
  end

  defp prompt_preview_size(preview) when is_map(preview) do
    Map.take(preview, [:character_count, :token_estimate, :character_budget, :truncated?])
  end

  defp planner_stage(opts, default) do
    stage = Keyword.get(opts, :planner_stage, default)

    if stage in WorkflowState.planner_stages() do
      stage
    else
      default
    end
  end

  defp planner_allowed_next_actions(opts, planner_stage) do
    case Keyword.get(opts, :allowed_next_actions) do
      actions when is_list(actions) and actions != [] ->
        actions

      _other ->
        WorkflowState.allowed_next_actions_for_planner_stage(
          planner_stage,
          Keyword.get(opts, :workflow_state)
        )
    end
  end

  def build_planner(scope, session, user_message, opts \\ [])

  def build_planner(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))
    planner_stage = planner_stage(opts, WorkflowState.initial_planner_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    recent_messages = Keyword.get(opts, :recent_messages, [])

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.planner(planner_stage, allowed_next_actions),
          "planner_contract",
          %{
            tenant_public_id: scope.tenant_public_id
          },
          Contracts.planner_phase(planner_stage)
        )
      ] ++
        build_planner_voice_messages() ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile)) ++
        pack_layers(WorkflowLayers.runtime_capability_layers(scope, opts, :planner))

    latest_user_message =
      tagged_message(:user, user_message.content_redacted, "latest_user_message", %{}, :planner)

    extra_context_messages =
      opts
      |> Keyword.get(:grounding_context)
      |> EvidenceLayers.planner_grounding_layers()
      |> pack_layers()

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, recent_messages,
        phase: :planner,
        prompt_budget: budget,
        max_context_tokens:
          context_token_budget(
            budget,
            fixed_messages ++ [latest_user_message]
          ),
        planner_stage: planner_stage,
        latest_message: user_message,
        extra_messages: extra_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: assembled_context.transcript_messages,
          metadata:
            %{
              "prompt_kind" => "planner",
              "planner_stage" => planner_stage,
              "agent_memory_context_read_only" => true,
              "planner_memory_write_allowed" => false
            }
            |> Map.merge(assembled_context.context_manifest_metadata)
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build_planner(
        %RuntimeScope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))
    planner_stage = planner_stage(opts, WorkflowState.initial_planner_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.planner(planner_stage, allowed_next_actions),
          "planner_contract",
          safe_runtime_metadata(scope),
          Contracts.planner_phase(planner_stage)
        )
      ] ++
        build_planner_voice_messages() ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile)) ++
        pack_layers(WorkflowLayers.runtime_capability_layers(scope, opts, :planner))

    latest_user_message =
      tagged_message(:user, user_message.content_redacted, "latest_user_message", %{}, :planner)

    context_messages =
      pack_layers(EvidenceLayers.planner_grounding_layers(Keyword.get(opts, :grounding_context))) ++
        runtime_recent_messages(Keyword.get(opts, :recent_messages, []))

    messages = fixed_messages ++ context_messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: [],
          metadata:
            %{
              "prompt_kind" => "planner",
              "planner_stage" => planner_stage,
              "runtime_scope" => safe_runtime_metadata(scope),
              "agent_memory_context_read_only" => true,
              "planner_memory_write_allowed" => false
            }
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build_tool_orchestrator(scope, session, user_message, opts \\ [])

  def build_tool_orchestrator(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.tool_orchestrator(),
          "tool_orchestrator_contract",
          %{tenant_public_id: scope.tenant_public_id},
          :tool_orchestrator
        )
      ] ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile))

    latest_user_message =
      tagged_message(
        :user,
        user_message.content_redacted,
        "latest_user_message",
        %{},
        :tool_orchestrator
      )

    extra_context_messages =
      pack_layers(EvidenceLayers.planner_grounding_layers(Keyword.get(opts, :grounding_context))) ++
        pack_layers(
          WorkflowLayers.tool_handoff_layers(
            opts,
            :tool_orchestrator,
            "tool_orchestrator_tool_state"
          )
        )

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, [],
        phase: :tool_orchestrator,
        prompt_budget: budget,
        max_context_tokens: context_token_budget(budget, fixed_messages ++ [latest_user_message]),
        latest_message: user_message,
        extra_messages: extra_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: assembled_context.transcript_messages,
          metadata:
            %{"prompt_kind" => "tool_orchestrator"}
            |> Map.merge(assembled_context.context_manifest_metadata)
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build_tool_orchestrator(
        %RuntimeScope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.tool_orchestrator(),
          "tool_orchestrator_contract",
          safe_runtime_metadata(scope),
          :tool_orchestrator
        )
      ] ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile))

    latest_user_message =
      tagged_message(
        :user,
        user_message.content_redacted,
        "latest_user_message",
        %{},
        :tool_orchestrator
      )

    context_messages =
      pack_layers(EvidenceLayers.planner_grounding_layers(Keyword.get(opts, :grounding_context))) ++
        pack_layers(
          WorkflowLayers.tool_handoff_layers(
            opts,
            :tool_orchestrator,
            "tool_orchestrator_tool_state"
          )
        )

    messages = fixed_messages ++ context_messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: [],
          metadata:
            %{
              "prompt_kind" => "tool_orchestrator",
              "runtime_scope" => safe_runtime_metadata(scope),
              "agent_memory_context_read_only" => true
            }
            |> Map.merge(prompt_window_metadata(window))
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build_planner_with_tool_state(scope, session, user_message, opts \\ [])

  def build_planner_with_tool_state(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))
    planner_stage = planner_stage(opts, WorkflowState.evidence_review_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.planner(planner_stage, allowed_next_actions),
          "planner_contract",
          %{tenant_public_id: scope.tenant_public_id},
          Contracts.planner_phase(planner_stage)
        )
      ] ++
        pack_layers(
          WorkflowLayers.runtime_capability_layers(
            scope,
            opts,
            Contracts.planner_phase(planner_stage)
          )
        )

    latest_user_message =
      tagged_message(
        :user,
        user_message.content_redacted,
        "latest_user_message",
        %{},
        Contracts.planner_phase(planner_stage)
      )

    review_context_messages =
      opts
      |> planner_review_context_layers(planner_stage)
      |> pack_layers()

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, [],
        phase: :planner,
        prompt_budget: budget,
        max_context_tokens:
          context_token_budget(
            budget,
            fixed_messages ++ [latest_user_message]
          ),
        planner_stage: planner_stage,
        planner_prompt_variant: planner_review_prompt_variant(planner_stage),
        latest_message: user_message,
        extra_messages: review_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: assembled_context.transcript_messages,
          metadata:
            assembled_context.context_manifest_metadata
            |> Map.merge(%{
              "prompt_kind" => "planner",
              "prompt_variant" => planner_review_prompt_variant(planner_stage),
              "planner_stage" => planner_stage,
              "evidence_review_view" => "compact_v2",
              "terminal_decision_view" => terminal_decision_view(planner_stage)
            })
            |> Map.merge(prompt_window_metadata(window))
            |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
            |> Map.new()
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def build_planner_with_tool_state(
        %RuntimeScope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))
    planner_stage = planner_stage(opts, WorkflowState.evidence_review_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    fixed_messages =
      [
        tagged_message(
          :system,
          Contracts.planner(planner_stage, allowed_next_actions),
          "planner_contract",
          safe_runtime_metadata(scope),
          Contracts.planner_phase(planner_stage)
        )
      ] ++
        pack_layers(
          WorkflowLayers.runtime_capability_layers(
            scope,
            opts,
            Contracts.planner_phase(planner_stage)
          )
        )

    latest_user_message =
      tagged_message(
        :user,
        user_message.content_redacted,
        "latest_user_message",
        %{},
        Contracts.planner_phase(planner_stage)
      )

    review_context_messages =
      opts
      |> planner_review_context_layers(planner_stage)
      |> pack_layers()

    messages = fixed_messages ++ review_context_messages ++ [latest_user_message]

    with {:ok, window} <- apply_prompt_window(messages, budget) do
      messages = window.messages

      context_manifest =
        PromptManifest.build(messages,
          transcript_messages: [],
          metadata:
            %{
              "prompt_kind" => "planner",
              "prompt_variant" => planner_review_prompt_variant(planner_stage),
              "planner_stage" => planner_stage,
              "runtime_scope" => safe_runtime_metadata(scope),
              "evidence_review_view" => "compact_v2",
              "terminal_decision_view" => terminal_decision_view(planner_stage),
              "agent_memory_context_read_only" => true
            }
            |> Map.merge(prompt_window_metadata(window))
            |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
            |> Map.new()
        )

      {:ok,
       %{
         messages: messages,
         input_hash: input_hash(messages),
         input_message_count: length(messages),
         session_public_id: session.public_id,
         context_manifest: context_manifest
       }}
    end
  end

  def append_planner_state(prompt, decision) when is_map(prompt) and is_map(decision) do
    messages =
      prompt.messages ++ pack_layers(WorkflowLayers.planner_state_layers(decision))

    %{
      prompt
      | messages: messages,
        input_hash: input_hash(messages),
        input_message_count: length(messages),
        context_manifest: PromptManifest.rebuild(messages, prompt.context_manifest)
    }
  end

  defp build_expertise_messages(profile) do
    case TenantExpertise.compile(profile) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "final_answer_tenant_expertise", %{}, :final_answer)]

      _other ->
        []
    end
  end

  defp build_planner_expertise_messages(profile) do
    case TenantExpertise.compile_for_planner(profile) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "planner_tenant_context", %{}, :planner)]

      _other ->
        []
    end
  end

  defp build_planner_voice_messages do
    [tagged_message(:system, AssistantVoice.planner(), "assistant_voice", %{}, :planner)]
  end

  defp build_final_voice_messages do
    [
      tagged_message(
        :system,
        AssistantVoice.final_answer(),
        "assistant_voice",
        %{},
        :final_answer
      )
    ]
  end

  defp build_recall_messages(recall_context) do
    case ContextRecall.prompt_text(recall_context) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "older_context_recall", %{}, :shared)]

      _other ->
        []
    end
  end

  defp runtime_recent_messages(messages) when is_list(messages) do
    messages
    |> Enum.take(-8)
    |> Enum.map(&recent_runtime_message/1)
    |> Enum.reject(&is_nil/1)
  end

  defp runtime_recent_messages(_messages), do: []

  defp recent_runtime_message(%ChatMessage{} = message) do
    role =
      case message.role do
        "assistant" -> :assistant
        "user" -> :user
        _other -> :user
      end

    tagged_message(role, message.content_redacted, "recent_transcript", %{}, :shared)
  end

  defp recent_runtime_message(_message), do: nil

  defp safe_runtime_metadata(%RuntimeScope{scope_type: "organization"} = scope) do
    %{
      "scope_type" => "organization",
      "assistant_role" => scope.role,
      "allowed_tenant_count" => length(scope.allowed_tenant_ids)
    }
  end

  defp safe_runtime_metadata(%RuntimeScope{scope_type: "tenant"} = scope) do
    %{
      "scope_type" => "tenant",
      "assistant_role" => scope.role,
      "allowed_tenant_count" => length(scope.allowed_tenant_ids)
    }
  end

  defp planner_review_context_layers(opts, "terminal_decision") do
    WorkflowLayers.workflow_state_layers(Keyword.get(opts, :workflow_state), :terminal_decision) ++
      EvidenceLayers.planner_review_evidence_layers(opts, "terminal_decision")
  end

  defp planner_review_context_layers(opts, _planner_stage) do
    WorkflowLayers.workflow_state_layers(Keyword.get(opts, :workflow_state), :planner_after_tools) ++
      EvidenceLayers.planner_review_evidence_layers(opts, "evidence_review")
  end

  defp planner_review_prompt_variant("terminal_decision"), do: "terminal_decision"
  defp planner_review_prompt_variant(_planner_stage), do: "after_tools"

  defp terminal_decision_view("terminal_decision"), do: "compact_v1"
  defp terminal_decision_view(_planner_stage), do: nil

  defp fixed_character_count(messages) do
    messages
    |> Enum.map(&String.length(&1.content))
    |> Enum.sum()
  end

  defp target_character_budget(budget) do
    budget
    |> Map.fetch!(:target_input_tokens)
    |> PromptBudget.token_to_character_budget()
  end

  defp context_token_budget(prompt_budget, reserved_messages) do
    budget = planner_prompt_budget(prompt_budget)

    max(budget.target_input_tokens - PromptBudget.messages_tokens(reserved_messages), 0)
  end

  defp character_budget_to_tokens(characters) when is_integer(characters) and characters > 0 do
    div(characters + 3, 4)
  end

  defp character_budget_to_tokens(_characters), do: 0

  defp planner_prompt_budget(%PromptBudget{} = budget), do: budget
  defp planner_prompt_budget(opts) when is_list(opts), do: PromptBudget.new(opts)
  defp planner_prompt_budget(_budget), do: PromptBudget.new()

  defp pack_layers(layers) when is_list(layers) do
    Enum.map(layers, fn
      %{role: role, content: content, layer: layer, phase: phase} = layer_spec ->
        tagged_message(role, content, layer, Map.get(layer_spec, :metadata, %{}), phase)
    end)
  end

  defp apply_prompt_window(messages, %PromptBudget{} = budget) do
    case PromptPack.enforce_window(messages, budget) do
      {:ok, window} ->
        {:ok, window}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp prompt_window_metadata(%{metadata: metadata}), do: %{"prompt_window" => metadata}

  defp tagged_message(role, content, layer, metadata, phase) do
    spec = prompt_spec(layer, phase)

    [PromptPack.layer(spec, content, role: role, metadata: Map.new(metadata))]
    |> PromptPack.build!(source: "prompt_builder")
    |> Map.fetch!(:messages)
    |> hd()
  end

  defp prompt_spec(layer, phase) do
    case PromptLayerRegistry.for_current_layer(layer, phase) do
      {:ok, spec} ->
        spec

      {:error, :not_found} ->
        layer
        |> PromptLayerRegistry.by_current_layer()
        |> List.first()
        |> case do
          nil ->
            raise ArgumentError,
                  "unknown prompt layer #{inspect(layer)} for phase #{inspect(phase)}"

          spec ->
            spec
        end
    end
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
