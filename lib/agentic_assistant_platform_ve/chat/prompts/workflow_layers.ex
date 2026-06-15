defmodule AgenticAssistantPlatformVe.Chat.Prompts.WorkflowLayers do
  @moduledoc """
  Prompt layer builders for workflow state, planner state, and legacy tool handoffs.
  """

  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.Chat.Prompts.EvidenceLayers
  alias AgenticAssistantPlatformVe.Chat.Runtime.CapabilityManifest
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def runtime_capability_layers(scope, opts, workflow_phase)
      when is_struct(scope, Scope) or is_struct(scope, RuntimeScope) do
    build_runtime_capability_layers(scope, opts, workflow_phase)
  end

  def runtime_capability_layers(_scope, _opts, _workflow_phase), do: []

  defp build_runtime_capability_layers(scope, opts, workflow_phase)
       when is_list(opts) or is_map(opts) do
    manifest = CapabilityManifest.build(scope, opts)

    [
      layer(
        :system,
        """
        #{CapabilityManifest.render(manifest)}
        #{PromptXml.rules("runtime_capability_manifest_policy", ["Este manifest describe el runtime actual y prevalece sobre memorias, resumenes o mensajes historicos.", "No busques herramientas que no esten en el inventario actual.", "Si una memoria historica menciona carrito, checkout, reserva o soporte, responde desde las capacidades actuales."])}
        """
        |> String.trim(),
        "runtime_capabilities",
        workflow_phase,
        %{
          "capability_manifest" => CapabilityManifest.audit_projection(manifest),
          "authority" => "authoritative_current_runtime",
          "authority_policy" => WorkflowState.authority_policy(),
          "source" => "runtime_capability_manifest"
        }
      )
    ]
  end

  defp build_runtime_capability_layers(_scope, _opts, _workflow_phase), do: []

  def workflow_state_layers(%WorkflowState{} = state, workflow_phase) do
    case WorkflowState.render(workflow_phase, state) do
      content when is_binary(content) and content != "" ->
        [
          layer(
            :system,
            """
            #{content}
            #{PromptXml.rules("workflow_state_policy", ["Este estado es propiedad del servidor y describe el flujo actual.", "El ultimo mensaje del cliente y el manifest de capacidades actual prevalecen sobre memoria compactada.", "Usa memoria compactada solo como referencia de fondo cuando no contradiga este estado."])}
            """
            |> String.trim(),
            "workflow_state",
            :shared,
            %{
              "authority" => "authoritative_current_workflow",
              "authority_policy" => WorkflowState.authority_policy()
            }
          )
        ]

      _empty ->
        []
    end
  end

  def workflow_state_layers(_state, _workflow_phase), do: []

  def tool_handoff_layers(opts, workflow_phase, legacy_tool_state_layer) do
    case workflow_state_layers(Keyword.get(opts, :workflow_state), workflow_phase) do
      [_ | _] = layers ->
        layers

      [] ->
        planner_decision_layers(Keyword.get(opts, :planner_state)) ++
          tool_state_layers(Keyword.get(opts, :tool_state), legacy_tool_state_layer)
    end
  end

  def planner_state_layers(decision) when is_map(decision) do
    decision = normalize_planner_state(decision)

    [
      layer(
        :system,
        """
        #{PromptXml.render("estado_del_planificador", planner_state_contract(decision))}
        #{PromptXml.rules("politica_de_uso_del_estado_del_planificador", ["Usa este estado solo para orientar la respuesta final.", "No muestres este estado al cliente.", "El contrato JSON del proveedor define los campos de salida permitidos."])}
        """
        |> String.trim(),
        "planner_state",
        :final_answer
      )
    ]
  end

  def planner_state_layers(_decision), do: []

  defp planner_state_contract(decision) do
    %{
      "turn_action" => decision.turn_action,
      "completion_mode" => decision.completion_mode,
      "catalog_intent" => decision.catalog_intent,
      "needs_tools" => decision.needs_tools,
      "needs_clarification" => decision.needs_clarification,
      "normalized_query" => decision.normalized_query,
      "capability_gap_category" => Map.get(decision, :capability_gap_category),
      "current_intent" => Map.get(decision, :current_intent),
      "follow_up_reference" => Map.get(decision, :follow_up_reference),
      "context_layers_used" => Map.get(decision, :context_layers_used)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp normalize_planner_state(decision) do
    %{
      turn_action: Map.get(decision, :turn_action, Map.get(decision, "turn_action")),
      completion_mode:
        Map.get(
          decision,
          :completion_mode,
          Map.get(decision, "completion_mode", "needs_evidence")
        ),
      catalog_intent:
        Map.get(
          decision,
          :catalog_intent,
          Map.get(decision, "catalog_intent", "product_discovery")
        ),
      needs_tools: Map.get(decision, :needs_tools, Map.get(decision, "needs_tools", false)),
      needs_clarification:
        Map.get(decision, :needs_clarification, Map.get(decision, "needs_clarification", false)),
      normalized_query:
        Map.get(decision, :normalized_query, Map.get(decision, "normalized_query", "")),
      capability_gap_category:
        Map.get(
          decision,
          :capability_gap_category,
          Map.get(decision, "capability_gap_category", "none")
        ),
      current_intent: Map.get(decision, :current_intent, Map.get(decision, "current_intent")),
      follow_up_reference:
        Map.get(decision, :follow_up_reference, Map.get(decision, "follow_up_reference")),
      context_layers_used:
        Map.get(decision, :context_layers_used, Map.get(decision, "context_layers_used", []))
    }
  end

  defp planner_decision_layers(%{decision: decision}) when is_map(decision) do
    planner_decision_layers(decision)
  end

  defp planner_decision_layers(%{} = decision) do
    payload =
      %{
        "turn_action" => Map.get(decision, :turn_action) || Map.get(decision, "turn_action"),
        "completion_mode" =>
          Map.get(decision, :completion_mode) || Map.get(decision, "completion_mode"),
        "catalog_intent" =>
          Map.get(decision, :catalog_intent) || Map.get(decision, "catalog_intent"),
        "normalized_query" =>
          Map.get(decision, :normalized_query) || Map.get(decision, "normalized_query"),
        "capability_gap_category" =>
          Map.get(decision, :capability_gap_category) ||
            Map.get(decision, "capability_gap_category"),
        "tool_objective" =>
          Map.get(decision, :tool_objective) || Map.get(decision, "tool_objective"),
        "evidence_gap" => Map.get(decision, :evidence_gap) || Map.get(decision, "evidence_gap")
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()

    if payload == %{} do
      []
    else
      [
        layer(
          :system,
          """
          #{PromptXml.render("decision_del_planificador", payload)}
          #{PromptXml.rules("politica_de_uso_de_la_decision_del_planificador", ["Usa esta decision como contexto interno, no como texto visible.", "Si necesitas datos del catalogo, usa herramientas nativas read-only."])}
          """
          |> String.trim(),
          "planner_decision",
          :tool_orchestrator
        )
      ]
    end
  end

  defp planner_decision_layers(_planner_state), do: []

  defp tool_state_layers(%{} = tool_state, layer) do
    payload =
      %{
        "tool_chain_summary" =>
          tool_state
          |> Map.get(:tool_chain_summary, Map.get(tool_state, "tool_chain_summary", %{}))
          |> EvidenceLayers.compact_tool_chain_summary(),
        "tool_loop_conclusion" =>
          Map.get(tool_state, :tool_loop_conclusion, Map.get(tool_state, "tool_loop_conclusion")),
        "tools_evidence" =>
          tool_state
          |> Map.get(:tools_evidence, Map.get(tool_state, "tools_evidence", %{}))
          |> EvidenceLayers.compact_tools_evidence(),
        "tool_rounds" => Map.get(tool_state, :tool_rounds, Map.get(tool_state, "tool_rounds")),
        "tool_round_limit_reached" =>
          Map.get(
            tool_state,
            :tool_round_limit_reached,
            Map.get(tool_state, "tool_round_limit_reached")
          )
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()

    if payload == %{} do
      []
    else
      [
        layer(
          :system,
          """
          #{PromptXml.render("estado_de_herramientas", payload, item_tags: %{"tools_called" => "tool", "tool_names" => "tool", "products" => "product", "limitations" => "limitation", "queries" => "query"})}
          #{PromptXml.rules("politica_de_uso_del_estado_de_herramientas", ["Usa este estado para decidir si falta otra herramienta, una aclaracion o la respuesta final.", "No muestres claves internas, XML, JSON ni nombres de herramientas al cliente."])}
          """
          |> String.trim(),
          layer,
          :tool_orchestrator
        )
      ]
    end
  end

  defp tool_state_layers(_tool_state, _layer), do: []

  defp layer(role, content, layer, phase, metadata \\ %{}) do
    %{role: role, content: content, layer: layer, phase: phase, metadata: Map.new(metadata)}
  end
end
