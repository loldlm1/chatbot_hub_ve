defmodule AgenticAssistantPlatformVe.Chat.PromptLayerRegistry do
  @moduledoc """
  Registry of current prompt layers and model-output contracts.

  The registry is metadata only; it does not store prompt content.
  """

  alias AgenticAssistantPlatformVe.Chat.PromptSpec

  @version "phase_50_prompt_layers_v1"
  @deterministic_preview_ids ~w(
    assistant_voice
    final_answer_contract
    planner_contract_after_tools
    planner_contract_initial
    planner_contract_terminal_decision
    tool_orchestrator_contract
    tool_orchestrator_preview
  )

  def version, do: @version

  def all do
    entries()
    |> Enum.map(&Map.put_new(&1, :version, @version))
    |> Enum.map(&PromptSpec.new!(&1))
  end

  def ids, do: Enum.map(all(), & &1.id)

  def by_id(id) when is_binary(id) do
    case Enum.find(all(), &(&1.id == id)) do
      nil -> {:error, :not_found}
      spec -> {:ok, spec}
    end
  end

  def by_id(_id), do: {:error, :not_found}

  def get!(id) do
    case by_id(id) do
      {:ok, spec} -> spec
      {:error, reason} -> raise ArgumentError, "unknown prompt layer #{inspect(id)}: #{reason}"
    end
  end

  def by_current_layer(layer) when is_binary(layer) do
    all()
    |> Enum.filter(&(&1.current_layer == layer))
  end

  def by_current_layer(_layer), do: []

  def for_current_layer(layer, phase) when is_binary(layer) do
    phase = normalize_phase(phase)

    layer
    |> by_current_layer()
    |> Enum.filter(&phase_allowed?(&1, phase))
    |> case do
      [] -> {:error, :not_found}
      [spec | _rest] -> {:ok, spec}
    end
  end

  def for_current_layer(_layer, _phase), do: {:error, :not_found}

  def for_current_layer!(layer, phase) do
    case for_current_layer(layer, phase) do
      {:ok, spec} -> spec
      {:error, reason} -> raise ArgumentError, "unknown current layer #{layer}: #{reason}"
    end
  end

  def allowed_for_phase(phase) do
    phase = normalize_phase(phase)

    all()
    |> Enum.filter(&phase_allowed?(&1, phase))
    |> Enum.sort_by(&{&1.priority, &1.id})
  end

  def cache_candidates do
    all()
    |> Enum.filter(& &1.cache_candidate?)
    |> Enum.sort_by(&{&1.priority, &1.id})
  end

  def deterministic_preview_supported?(%PromptSpec{} = spec),
    do: deterministic_preview_supported?(spec.id)

  def deterministic_preview_supported?(id) when is_binary(id),
    do: id in @deterministic_preview_ids

  def deterministic_preview_supported?(_id), do: false

  defp phase_allowed?(%PromptSpec{phase: :shared}, _phase), do: true
  defp phase_allowed?(%PromptSpec{phase: phase}, phase), do: true
  defp phase_allowed?(_spec, _phase), do: false

  defp normalize_phase(phase) when is_atom(phase), do: phase

  defp normalize_phase(phase) when is_binary(phase) do
    phase =
      phase
      |> String.trim()
      |> String.replace("-", "_")

    entries()
    |> Enum.map(& &1.phase)
    |> Enum.uniq()
    |> Enum.find(:unknown, &(Atom.to_string(&1) == phase))
  end

  defp normalize_phase(_phase), do: :unknown

  defp entries do
    [
      %{
        id: "planner_contract_initial",
        current_layer: "planner_contract",
        owner: "Chat.Prompts.Contracts",
        phase: :planner,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 1_200
      },
      %{
        id: "planner_contract_after_tools",
        current_layer: "planner_contract",
        owner: "Chat.Prompts.Contracts",
        phase: :planner_after_tools,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 1_200
      },
      %{
        id: "planner_contract_terminal_decision",
        current_layer: "planner_contract",
        owner: "Chat.Prompts.Contracts",
        phase: :terminal_decision,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 1_200
      },
      %{
        id: "tool_orchestrator_contract",
        current_layer: "tool_orchestrator_contract",
        owner: "Chat.Prompts.Contracts",
        phase: :tool_orchestrator,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 700
      },
      %{
        id: "tool_orchestrator_preview",
        current_layer: "tool_orchestrator",
        owner: "Chat.Prompts.Contracts",
        phase: :admin_preview,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 700
      },
      %{
        id: "final_answer_contract",
        current_layer: "final_answer_contract",
        owner: "Chat.Prompts.Contracts",
        phase: :final_answer,
        role: :system,
        format: :xml,
        tier: :stable,
        determinism: :deterministic,
        persistence_policy: :hash_only,
        priority: 10,
        token_cap: 700
      },
      shared_entry("assistant_voice", "assistant_voice", "Chat.AssistantVoice", :stable, 20, 250),
      phase_entry(
        "final_answer_tenant_expertise",
        "final_answer_tenant_expertise",
        "Chat.TenantExpertise",
        :final_answer,
        :context,
        40,
        500
      ),
      phase_entry(
        "planner_tenant_context",
        "planner_tenant_context",
        "Chat.TenantExpertise",
        :planner,
        :context,
        40,
        500
      ),
      shared_entry(
        "runtime_capability_manifest",
        "runtime_capabilities",
        "Chat.Runtime.CapabilityManifest",
        :context,
        45,
        900
      ),
      shared_entry(
        "agent_memory_summary",
        "summary",
        "AgentMemory.ContextAssembler",
        :context,
        60
      ),
      shared_entry(
        "agent_memory_current_state",
        "current_state",
        "AgentMemory.ContextAssembler",
        :context,
        55
      ),
      shared_entry(
        "agent_memory_peer_card",
        "peer_card",
        "AgentMemory.ContextAssembler",
        :context,
        65
      ),
      shared_entry(
        "agent_memory_commitments",
        "commitments",
        "AgentMemory.ContextAssembler",
        :context,
        62
      ),
      shared_entry(
        "agent_memory_relevant_conclusions",
        "relevant_conclusions",
        "AgentMemory.ContextAssembler",
        :context,
        68
      ),
      shared_entry(
        "agent_memory_contradictions",
        "contradictions",
        "AgentMemory.ContextAssembler",
        :context,
        66
      ),
      shared_entry(
        "agent_memory_negative_findings",
        "negative_findings",
        "AgentMemory.ContextAssembler",
        :context,
        67
      ),
      shared_entry(
        "older_context_recall",
        "older_context_recall",
        "Chat.ContextRecall",
        :context,
        70
      ),
      phase_entry(
        "rag_or_tool_evidence",
        "grounding_context",
        "Chat.Prompts.EvidenceLayers",
        :final_answer,
        :context,
        75
      ),
      phase_entry(
        "planner_grounding",
        "planner_grounding",
        "Chat.Prompts.EvidenceLayers",
        :planner,
        :context,
        75
      ),
      shared_entry(
        "workflow_state",
        "workflow_state",
        "Chat.Prompts.WorkflowLayers",
        :volatile,
        80
      ),
      phase_entry(
        "planner_state",
        "planner_state",
        "Chat.Prompts.WorkflowLayers",
        :final_answer,
        :volatile,
        85
      ),
      phase_entry(
        "evidence_review_context",
        "evidence_review_context",
        "Chat.Prompts.EvidenceLayers",
        :planner_after_tools,
        :volatile,
        90
      ),
      phase_entry(
        "terminal_decision_context",
        "terminal_decision_context",
        "Chat.Prompts.EvidenceLayers",
        :terminal_decision,
        :volatile,
        90
      ),
      phase_entry(
        "recent_transcript",
        "recent_transcript",
        "AgentMemory.ContextAssembler",
        :final_answer,
        :volatile,
        100,
        nil,
        :mixed
      ),
      phase_entry(
        "planner_recent_transcript",
        "planner_recent_transcript",
        "AgentMemory.ContextAssembler",
        :planner,
        :volatile,
        100,
        nil,
        :mixed
      ),
      phase_entry(
        "latest_user_message",
        "latest_user_message",
        "Chat.PromptBuilder",
        :planner,
        :volatile,
        110,
        nil,
        :user,
        :text
      ),
      phase_entry(
        "legacy_planner_decision",
        "planner_decision",
        "Chat.Prompts.WorkflowLayers",
        :tool_orchestrator,
        :volatile,
        85,
        nil,
        :system,
        :xml,
        "legacy"
      ),
      phase_entry(
        "legacy_tool_orchestrator_tool_state",
        "tool_orchestrator_tool_state",
        "Chat.Prompts.WorkflowLayers",
        :tool_orchestrator,
        :volatile,
        90,
        nil,
        :system,
        :xml,
        "legacy"
      ),
      model_output_entry(
        "planner_json_output",
        "Chat.Runtime.PlannerPhase",
        :planner,
        "chat.planner_decision.v1",
        200
      ),
      model_output_entry(
        "tool_orchestrator_tool_call_output",
        "Chat.Runtime.NativeToolOrchestratorPhase",
        :tool_orchestrator,
        "chat.native_tool_call.v1",
        200
      ),
      model_output_entry(
        "final_answer_json_output",
        "Chat.Runtime.FinalAnswerPhase",
        :final_answer,
        "chat.final_answer.v1",
        200
      ),
      model_output_entry(
        "agent_memory_specialist_output",
        "AgentMemory",
        :agent_memory,
        "agent_memory.specialist_output.v1",
        200
      )
    ]
  end

  defp shared_entry(id, layer, owner, tier, priority, token_cap \\ nil) do
    phase_entry(id, layer, owner, :shared, tier, priority, token_cap)
  end

  defp phase_entry(
         id,
         layer,
         owner,
         phase,
         tier,
         priority,
         token_cap \\ nil,
         role \\ :system,
         format \\ :xml,
         status \\ nil
       ) do
    %{
      id: id,
      version: @version,
      current_layer: layer,
      owner: owner,
      phase: phase,
      role: role,
      format: format,
      tier: tier,
      determinism: :deterministic,
      persistence_policy: :hash_only,
      priority: priority,
      token_cap: token_cap,
      status: status
    }
  end

  defp model_output_entry(id, owner, phase, schema_ref, priority) do
    %{
      id: id,
      version: @version,
      owner: owner,
      phase: phase,
      role: :model,
      format: :json_schema,
      tier: :model_output,
      determinism: :non_deterministic,
      persistence_policy: :safe_metadata,
      priority: priority,
      schema_ref: schema_ref,
      cache_candidate?: false
    }
  end
end
