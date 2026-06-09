defmodule ChatbotHubVe.AdminOperations.PromptPreview do
  @moduledoc """
  Owner-admin prompt preview read model.

  This module reconstructs only two safe classes of prompt evidence:

  * current server-owned deterministic prompt contracts
  * bounded redacted previews from retained admin-safe context

  It never reads provider bodies, hidden reasoning, raw customer messages, tokens,
  or persisted prompt content.
  """

  alias ChatbotHubVe.AgentMemory.ContextAssembler
  alias ChatbotHubVe.Audit.JSONSanitizer
  alias ChatbotHubVe.Chat.AssistantVoice
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.PromptLayerRegistry
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.TenantExpertise

  @states ~w(
    deterministic_exact
    deterministic_current_registry
    redacted_preview
    hash_only_unavailable
    not_reconstructable
  )a

  @dynamic_preview_layers MapSet.new(~w(
    evidence_review_context
    final_answer_tenant_expertise
    latest_user_message
    legacy_planner_decision
    legacy_tool_orchestrator_tool_state
    planner_grounding
    planner_recent_transcript
    planner_state
    planner_tenant_context
    rag_or_tool_evidence
    recent_transcript
    runtime_capabilities
    terminal_decision_context
    workflow_state
  ))

  @memory_preview_layers MapSet.new(~w(
    agent_memory_current_state
    agent_memory_summary
    current_state
    summary
  ))

  @workflow_preview_layers MapSet.new(~w(
    evidence_review_context
    legacy_planner_decision
    legacy_tool_orchestrator_tool_state
    planner_state
    terminal_decision_context
    workflow_state
  ))

  @evidence_preview_layers MapSet.new(~w(
    planner_grounding
    rag_or_tool_evidence
  ))

  @max_preview_chars 6_000
  @contract "prompt_preview_v1"
  @availability_contract "prompt_preview_availability_v1"

  def states, do: @states

  def key(evidence, layer, message) do
    [
      value(evidence, :id, "unpersisted"),
      value(layer, :index, "layer"),
      value(message, :index, "message")
    ]
    |> Enum.map(&to_string/1)
    |> Enum.join(":")
  end

  def availability(layer, message \\ %{}) do
    state = availability_state(layer, message)

    %{
      availability_contract: @availability_contract,
      state: state,
      label: state_label(state),
      revealable?: state in [:deterministic_current_registry, :redacted_preview],
      copy: availability_copy(state)
    }
  end

  def state_label(:deterministic_exact), do: "Deterministic exact"
  def state_label(:deterministic_current_registry), do: "Current registry"
  def state_label(:redacted_preview), do: "Redacted preview"
  def state_label(:hash_only_unavailable), do: "Hash only"
  def state_label(:not_reconstructable), do: "Not reconstructable"
  def state_label(state), do: state |> to_string() |> String.replace("_", " ")

  def reveal_from_workspace(workspace, params, opts \\ []) do
    evidence_id = param(params, "evidence_id")
    layer_index = param(params, "layer_index")
    message_index = param(params, "message_index")

    with {:ok, evidence} <- find_evidence(workspace, evidence_id) do
      reveal(evidence, layer_index, message_index, context_from_workspace(workspace, opts))
    end
  end

  def reveal(evidence, layer_index, message_index, context \\ %{}) do
    with {:ok, layer} <- find_index(value(evidence, :layers, []), layer_index),
         {:ok, message} <- find_index(value(layer, :messages, []), message_index) do
      do_reveal(evidence, layer, message, context)
    end
  end

  def context_from_workspace(workspace, opts \\ []) do
    diagnostics = value(workspace, :diagnostics, %{})

    %{
      assistant_profile: Keyword.get(opts, :assistant_profile),
      current_summary: value(diagnostics, :current_summary),
      redacted_context: value(workspace, :redacted_context, %{}),
      rendered_grounding: value(diagnostics, :rendered_grounding, %{}),
      retrieval_traces: value(diagnostics, :retrieval_traces, []),
      tool_calls: value(diagnostics, :tool_calls, []),
      workflow_state_snapshots: value(diagnostics, :workflow_state_snapshots, [])
    }
  end

  defp do_reveal(evidence, layer, message, context) do
    case deterministic_text(evidence, layer) do
      {:ok, text, source_label} ->
        {:ok, deterministic_preview(evidence, layer, message, text, source_label)}

      :error ->
        dynamic_preview(evidence, layer, message, context)
    end
  end

  defp deterministic_preview(evidence, layer, message, text, source_label) do
    sha256 = content_sha256(text)
    stored_sha256 = value(message, :content_sha256)
    stored_version = value(message, :layer_version)
    registry_version = PromptLayerRegistry.version()
    hash_match? = stored_sha256 == sha256
    version_match? = stored_version == registry_version

    state =
      if hash_match? and version_match?,
        do: :deterministic_exact,
        else: :deterministic_current_registry

    build_preview(evidence, layer, message, state, text,
      source_label: source_label,
      exact?: state == :deterministic_exact,
      sha256: sha256,
      content_sha256_matches?: hash_match?,
      layer_version_matches?: version_match?,
      warnings: deterministic_warnings(hash_match?, version_match?)
    )
  end

  defp dynamic_preview(evidence, layer, message, context) do
    case dynamic_text(layer, message, context) do
      {:ok, text, source_label} ->
        {text, redaction_metadata} = Redactor.redact_preview(text, max_chars: @max_preview_chars)

        if text == "" do
          {:ok,
           unavailable_preview(evidence, layer, message, :not_reconstructable,
             source_label: source_label
           )}
        else
          {:ok,
           build_preview(evidence, layer, message, :redacted_preview, text,
             source_label: source_label,
             exact?: false,
             redaction_metadata: redaction_metadata,
             warnings: [
               "Redacted preview rebuilt from retained safe context; exact historical prompt text is not persisted."
             ]
           )}
        end

      {:error, :hash_only_unavailable} ->
        {:ok,
         unavailable_preview(evidence, layer, message, :hash_only_unavailable,
           source_label: "hash_only"
         )}

      {:error, _reason} ->
        {:ok,
         unavailable_preview(evidence, layer, message, :not_reconstructable,
           source_label: "safe_context_unavailable"
         )}
    end
  end

  defp build_preview(evidence, layer, message, state, content, opts) do
    content = String.slice(content, 0, @max_preview_chars)

    %{
      preview_contract: @contract,
      key: key(evidence, layer, message),
      evidence_id: value(evidence, :id),
      attempt_id: value(evidence, :llm_attempt_id),
      layer_id: value(layer, :layer_id),
      layer_name: value(layer, :name),
      layer_index: value(layer, :index),
      message_index: value(message, :index),
      role: value(message, :role),
      format_label: value(message, :format_label),
      state: state,
      label: state_label(state),
      preview_type: preview_type(state),
      exact?: Keyword.get(opts, :exact?, false),
      available?: true,
      copyable?: true,
      source_label: Keyword.get(opts, :source_label, "safe_preview"),
      content: content,
      character_count: String.length(content),
      redaction_metadata: Keyword.get(opts, :redaction_metadata, %{}),
      content_sha256: value(message, :content_sha256),
      sha256: Keyword.get(opts, :sha256),
      content_sha256_matches?: Keyword.get(opts, :content_sha256_matches?),
      layer_version: value(message, :layer_version),
      layer_version_matches?: Keyword.get(opts, :layer_version_matches?),
      registry_version: PromptLayerRegistry.version(),
      warnings: Keyword.get(opts, :warnings, []),
      copy_policy:
        "Owner-admin preview only. It is not included in safe exports and every reveal is audited."
    }
  end

  defp unavailable_preview(evidence, layer, message, state, opts) do
    %{
      preview_contract: @contract,
      key: key(evidence, layer, message),
      evidence_id: value(evidence, :id),
      attempt_id: value(evidence, :llm_attempt_id),
      layer_id: value(layer, :layer_id),
      layer_name: value(layer, :name),
      layer_index: value(layer, :index),
      message_index: value(message, :index),
      role: value(message, :role),
      format_label: value(message, :format_label),
      state: state,
      label: state_label(state),
      preview_type: preview_type(state),
      exact?: false,
      available?: false,
      copyable?: false,
      source_label: Keyword.get(opts, :source_label, "unavailable"),
      content: nil,
      character_count: 0,
      content_sha256: value(message, :content_sha256),
      layer_version: value(message, :layer_version),
      registry_version: PromptLayerRegistry.version(),
      warnings: [availability_copy(state)],
      copy_policy: "No prompt text was reconstructed for this layer."
    }
  end

  defp deterministic_text(evidence, layer) do
    with spec when not is_nil(spec) <- spec_for_layer(evidence, layer),
         true <- PromptLayerRegistry.deterministic_preview_supported?(spec),
         {:ok, text, source_label} <- deterministic_text_for(spec, evidence, layer) do
      {:ok, text, source_label}
    else
      _other -> :error
    end
  end

  defp deterministic_text_for(%{id: "final_answer_contract"}, _evidence, _layer),
    do: {:ok, PromptBuilder.system_prompt(), "Chat.Prompts.Contracts.final_answer/current"}

  defp deterministic_text_for(%{id: id}, evidence, layer)
       when id in [
              "planner_contract_initial",
              "planner_contract_after_tools",
              "planner_contract_terminal_decision"
            ] do
    stage = planner_stage_for(id, evidence, layer)

    {:ok, PromptBuilder.planner_prompt(stage), "Chat.Prompts.Contracts.planner/current/#{stage}"}
  end

  defp deterministic_text_for(%{id: id}, _evidence, _layer)
       when id in ["tool_orchestrator_contract", "tool_orchestrator_preview"],
       do:
         {:ok, PromptBuilder.tool_orchestrator_prompt(),
          "Chat.Prompts.Contracts.tool_orchestrator/current"}

  defp deterministic_text_for(%{id: "assistant_voice"}, evidence, layer) do
    text =
      if planner_voice?(evidence, layer),
        do: AssistantVoice.planner(),
        else: AssistantVoice.final_answer()

    {:ok, text, "Chat.AssistantVoice/current"}
  end

  defp deterministic_text_for(_spec, _evidence, _layer), do: :error

  defp dynamic_text(layer, message, context) do
    name = value(layer, :name, "")

    cond do
      name == "latest_user_message" ->
        latest_user_message_preview(message, context)

      name in ["recent_transcript", "planner_recent_transcript"] ->
        transcript_preview(context)

      name == "final_answer_tenant_expertise" ->
        tenant_expertise_preview(context, :final_answer)

      name == "planner_tenant_context" ->
        tenant_expertise_preview(context, :planner)

      name == "runtime_capabilities" ->
        runtime_capability_preview(message)

      MapSet.member?(@workflow_preview_layers, name) ->
        safe_payload_preview(%{
          "workflow_state_snapshots" => value(context, :workflow_state_snapshots, [])
        })

      MapSet.member?(@evidence_preview_layers, name) ->
        safe_payload_preview(%{
          "rendered_grounding" => value(context, :rendered_grounding, %{}),
          "retrieval_traces" => value(context, :retrieval_traces, []),
          "tool_calls" => value(context, :tool_calls, [])
        })

      MapSet.member?(@memory_preview_layers, name) ->
        safe_payload_preview(%{"current_summary" => value(context, :current_summary)})

      dynamic_layer?(layer) ->
        {:error, :not_reconstructable}

      true ->
        {:error, :hash_only_unavailable}
    end
  end

  defp latest_user_message_preview(message, context) do
    messages = context_messages(context)
    sequence = message |> value(:source_metadata, %{}) |> value(:sequence)

    match =
      find_context_message(messages, sequence) ||
        messages
        |> Enum.reverse()
        |> Enum.find(&(value(&1, :role) == "user"))

    case match do
      nil -> {:error, :not_reconstructable}
      message -> {:ok, context_message_line(message), "bounded_redacted_context"}
    end
  end

  defp transcript_preview(context) do
    context
    |> context_messages()
    |> ContextAssembler.redacted_transcript_preview()
    |> case do
      "" -> {:error, :not_reconstructable}
      text -> {:ok, text, "bounded_redacted_context"}
    end
  end

  defp tenant_expertise_preview(context, phase) do
    profile = value(context, :assistant_profile)

    preview =
      case phase do
        :planner -> TenantExpertise.planner_preview(profile)
        :final_answer -> TenantExpertise.preview(profile)
      end

    case preview.content do
      text when is_binary(text) and text != "" ->
        {:ok, text, "current_tenant_expertise_preview"}

      _empty ->
        {:error, :not_reconstructable}
    end
  end

  defp runtime_capability_preview(message) do
    message
    |> value(:source_metadata, %{})
    |> value(:capability_manifest, %{})
    |> case do
      manifest when is_map(manifest) and map_size(manifest) > 0 ->
        {:ok, safe_json(manifest), "stored_safe_capability_manifest_metadata"}

      _empty ->
        {:error, :not_reconstructable}
    end
  end

  defp safe_payload_preview(payload) when is_map(payload) do
    payload =
      payload
      |> Enum.reject(fn {_key, value} -> value in [nil, [], %{}] end)
      |> Map.new()

    if payload == %{} do
      {:error, :not_reconstructable}
    else
      {:ok, safe_json(payload), "safe_structured_context"}
    end
  end

  defp availability_state(layer, _message) do
    case spec_for_layer(%{}, layer) do
      spec when not is_nil(spec) ->
        cond do
          PromptLayerRegistry.deterministic_preview_supported?(spec) ->
            :deterministic_current_registry

          dynamic_layer?(layer) ->
            :redacted_preview

          true ->
            :hash_only_unavailable
        end

      _spec ->
        if dynamic_layer?(layer), do: :redacted_preview, else: :not_reconstructable
    end
  end

  defp dynamic_layer?(layer) do
    name = value(layer, :name, "")
    tier = value(layer, :tier, "")

    MapSet.member?(@dynamic_preview_layers, name) or
      MapSet.member?(@memory_preview_layers, name) or
      tier in ["context", "volatile"]
  end

  defp spec_for_layer(evidence, layer) do
    layer_id = value(layer, :layer_id)
    layer_name = value(layer, :name)

    phase =
      value(layer, :phase) || value(evidence, :workflow_phase) ||
        summary_value(evidence, :prompt_kind)

    with id when is_binary(id) and id not in ["", "unregistered"] <- layer_id,
         {:ok, spec} <- PromptLayerRegistry.by_id(id) do
      spec
    else
      _other ->
        case PromptLayerRegistry.for_current_layer(layer_name, phase) do
          {:ok, spec} ->
            spec

          {:error, :not_found} ->
            layer_name |> PromptLayerRegistry.by_current_layer() |> List.first()
        end
    end
  end

  defp planner_stage_for("planner_contract_after_tools", _evidence, _layer), do: "evidence_review"

  defp planner_stage_for("planner_contract_terminal_decision", _evidence, _layer),
    do: "terminal_decision"

  defp planner_stage_for(_id, evidence, layer) do
    cond do
      value(layer, :phase) == "planner_after_tools" ->
        "evidence_review"

      value(layer, :phase) == "terminal_decision" ->
        "terminal_decision"

      summary_value(evidence, :planner_stage) in ["evidence_review", "terminal_decision"] ->
        summary_value(evidence, :planner_stage)

      true ->
        "initial_plan"
    end
  end

  defp planner_voice?(evidence, layer) do
    phase =
      value(layer, :phase) || value(evidence, :workflow_phase) ||
        summary_value(evidence, :prompt_kind)

    phase in ["planner", "planner_after_tools", "terminal_decision", "tool_orchestrator"] or
      summary_value(evidence, :prompt_kind) in ["planner", "tool_orchestrator"]
  end

  defp deterministic_warnings(true, true), do: []

  defp deterministic_warnings(hash_match?, version_match?) do
    []
    |> maybe_cons(
      !hash_match?,
      "Current registry text does not match the persisted content hash."
    )
    |> maybe_cons(
      !version_match?,
      "Stored layer version does not match the current registry version."
    )
    |> Enum.reverse()
  end

  defp availability_copy(:deterministic_exact),
    do: "Deterministic registry text matched the persisted hash and version."

  defp availability_copy(:deterministic_current_registry),
    do:
      "Current deterministic registry text can be shown, but exact historical text must be verified on reveal."

  defp availability_copy(:redacted_preview),
    do: "A bounded redacted preview can be rebuilt only when safe retained context is available."

  defp availability_copy(:hash_only_unavailable),
    do: "This layer intentionally remains hash-only; no prompt text is reconstructed."

  defp availability_copy(:not_reconstructable),
    do: "The original layer cannot be reconstructed from retained safe context."

  defp preview_type(state) when state in [:deterministic_exact, :deterministic_current_registry],
    do: "deterministic"

  defp preview_type(:redacted_preview), do: "redacted_dynamic"
  defp preview_type(_state), do: "unavailable"

  defp find_evidence(workspace, evidence_id) do
    manifests =
      workspace
      |> value(:diagnostics, %{})
      |> value(:prompt_manifests, [])

    manifests
    |> Enum.find(&(to_string(value(&1, :id)) == to_string(evidence_id)))
    |> case do
      nil -> {:error, :not_found}
      evidence -> {:ok, evidence}
    end
  end

  defp find_index(rows, index) when is_list(rows) do
    index = integer(index)

    rows
    |> Enum.find(&(integer(value(&1, :index)) == index))
    |> case do
      nil -> {:error, :not_found}
      row -> {:ok, row}
    end
  end

  defp find_index(_rows, _index), do: {:error, :not_found}

  defp find_context_message(messages, nil), do: find_context_message(messages, "")

  defp find_context_message(messages, sequence) do
    sequence = to_string(sequence)
    Enum.find(messages, &(to_string(value(&1, :sequence)) == sequence))
  end

  defp context_messages(context) do
    context
    |> value(:redacted_context, %{})
    |> value(:messages, [])
    |> List.wrap()
  end

  defp context_message_line(message) do
    sequence = value(message, :sequence, "-")
    role = value(message, :role, "message")
    content = value(message, :content_redacted) || value(message, :content) || ""
    "#{sequence} #{role}: #{content}"
  end

  defp safe_json(value) do
    value
    |> JSONSanitizer.sanitize(max_string_chars: 2_000, max_list_items: 40, max_map_keys: 80)
    |> Jason.encode!(pretty: true)
  end

  defp content_sha256(content) do
    content
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp maybe_cons(list, true, value), do: [value | list]
  defp maybe_cons(list, false, _value), do: list

  defp summary_value(evidence, key), do: evidence |> value(:summary, %{}) |> value(key)

  defp param(params, key) when is_map(params) do
    Map.get(params, key) || Map.get(params, param_atom(key))
  end

  defp param(_params, _key), do: nil

  defp param_atom("evidence_id"), do: :evidence_id
  defp param_atom("layer_index"), do: :layer_index
  defp param_atom("message_index"), do: :message_index
  defp param_atom(_key), do: :unknown

  defp integer(value) when is_integer(value), do: value

  defp integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> 0
    end
  end

  defp integer(_value), do: 0

  defp value(map, key, default \\ nil)

  defp value(map, key, default) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, nil} -> Map.get(map, to_string(key), default)
      {:ok, value} -> value
      :error -> Map.get(map, to_string(key), default)
    end
  end

  defp value(_map, _key, default), do: default
end
