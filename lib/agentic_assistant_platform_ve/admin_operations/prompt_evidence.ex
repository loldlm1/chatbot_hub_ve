defmodule AgenticAssistantPlatformVe.AdminOperations.PromptEvidence do
  @moduledoc """
  Admin-safe prompt evidence read model.

  Converts persisted Phase 50 prompt manifests into a stable evidence contract
  for turn and attempt workspaces. The contract exposes prompt architecture,
  formats, hashes, layer selection, and token budgets without reconstructing
  prompt content.
  """

  alias AgenticAssistantPlatformVe.AdminOperations.SafeEvidenceFormatter
  alias AgenticAssistantPlatformVe.AdminOperations.PromptPreview
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.PromptManifest

  @contract "prompt_evidence_v1"

  @spec list(list()) :: list(map())
  def list(manifests) when is_list(manifests), do: Enum.map(manifests, &build/1)
  def list(_manifests), do: []

  @spec ensure(map()) :: map()
  def ensure(%{} = evidence) do
    if value(evidence, :evidence_contract) == @contract, do: evidence, else: build(evidence)
  end

  @spec build(map()) :: map()
  def build(%{} = manifest) do
    scrubbed = scrub(manifest)
    metadata = scrubbed["metadata"] || %{}
    phase = manifest_phase(manifest, metadata)

    layers =
      scrubbed
      |> Map.get("layers", [])
      |> Enum.with_index()
      |> Enum.map(fn {layer, index} -> layer_evidence(layer, index, phase) end)

    omitted_layers = omitted_layers(metadata, phase)
    source_tokens = source_tokens(scrubbed["source_tokens"] || %{})
    budget = budget(scrubbed, layers, source_tokens, metadata)
    format_label = aggregate_format_label(layers)
    runtime_capabilities = runtime_capabilities(layers)

    summary = %{
      workflow_phase: value(manifest, :workflow_phase) || phase || "unavailable",
      prompt_kind: metadata["prompt_kind"] || "unavailable",
      prompt_variant: metadata["prompt_variant"] || "unavailable",
      planner_stage: metadata["planner_stage"] || "unavailable",
      format_label: format_label,
      input_message_count: value(manifest, :input_message_count, 0),
      input_token_estimate: scrubbed["input_token_estimate"],
      selected_layer_count: length(layers),
      omitted_layer_count: length(omitted_layers),
      message_count: Enum.reduce(layers, 0, &(&2 + &1.message_count)),
      source_total_tokens: budget.source_total_tokens,
      budget_state: budget.state,
      runtime_capability_layer_count: runtime_capabilities.layer_count,
      runtime_currently_unavailable_count: runtime_capabilities.currently_unavailable_count,
      registry_version: PromptLayerRegistry.version()
    }

    %{
      evidence_contract: @contract,
      id: value(manifest, :id, "unpersisted"),
      llm_attempt_id: value(manifest, :llm_attempt_id),
      workflow_phase: value(manifest, :workflow_phase) || phase || "unavailable",
      summary: summary,
      budget: budget,
      layers: layers,
      omitted_layers: omitted_layers,
      diagnostics: %{
        selected_layers: selected_layer_rows(layers),
        omitted_layers: omitted_layers,
        source_tokens: source_tokens,
        source_reconciliation: source_reconciliation(budget),
        format_sources: format_sources(layers),
        runtime_capabilities: runtime_capabilities,
        tier_hashes: metadata["tier_hashes"] || %{},
        copy_policy:
          "Copy controls use the exact visible safe representation; prompt content is unavailable."
      },
      raw_safe_metadata:
        raw_safe_metadata(manifest, scrubbed, summary, budget, runtime_capabilities),
      inserted_at: value(manifest, :inserted_at)
    }
  end

  def build(_manifest), do: build(%{})

  defp scrub(manifest) do
    PromptManifest.scrub(%{
      "layers" => value(manifest, :layers, []),
      "source_tokens" => value(manifest, :source_tokens, %{}),
      "input_token_estimate" => value(manifest, :input_token_estimate, 0),
      "memory_snapshot" => value(manifest, :memory_snapshot, %{}),
      "summary_snapshot" => value(manifest, :summary_snapshot, %{}),
      "transcript_range" => value(manifest, :transcript_range, %{}),
      "recall" => value(manifest, :recall, %{}),
      "metadata" => value(manifest, :metadata, %{})
    })
  end

  defp layer_evidence(layer, index, manifest_phase) do
    spec = spec_for_layer(layer, manifest_phase)
    format = layer_format(layer, spec)
    format_label = format_label(format)
    messages = layer_messages(layer, format, spec)
    token_estimate = integer(layer["token_estimate"])

    %{
      index: index + 1,
      name: layer["name"] || "unclassified",
      layer_id: layer["layer_id"] || spec_value(spec, :id) || "unregistered",
      owner: layer["owner"] || spec_value(spec, :owner) || "unregistered",
      phase: layer["phase"] || spec_value(spec, :phase) || manifest_phase || "shared",
      tier: layer["tier"] || spec_value(spec, :tier) || "unavailable",
      determinism: spec_value(spec, :determinism) || "unavailable",
      format: format,
      format_label: format_label,
      format_source: if(spec, do: "registry", else: "stored_manifest"),
      persistence_policy:
        layer["persistence_policy"] || spec_value(spec, :persistence_policy) || "unavailable",
      token_estimate: token_estimate,
      message_count: length(messages),
      selection_state: :selected,
      selection_reason: "Selected in the persisted safe manifest.",
      messages: messages,
      preview:
        PromptPreview.availability(%{
          name: layer["name"] || "unclassified",
          layer_id: layer["layer_id"] || spec_value(spec, :id) || "unregistered",
          tier: layer["tier"] || spec_value(spec, :tier) || "unavailable",
          phase: layer["phase"] || spec_value(spec, :phase) || manifest_phase || "shared"
        })
    }
  end

  defp layer_messages(layer, layer_format, spec) do
    layer
    |> Map.get("messages", [])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.with_index()
    |> Enum.map(fn {message, index} ->
      message_payload = %{
        "role" => message["role"] || "message",
        "format" => message["format"] || layer_format,
        "content_sha256" => message["content_sha256"],
        "token_estimate" => integer(message["token_estimate"]),
        "layer_id" => message["layer_id"] || layer["layer_id"] || spec_value(spec, :id),
        "layer_version" => message["layer_version"] || spec_value(spec, :version),
        "tier" => message["tier"] || layer["tier"] || spec_value(spec, :tier),
        "persistence_policy" => message["persistence_policy"],
        "source_metadata" => message["source_metadata"] || %{}
      }

      representation =
        SafeEvidenceFormatter.format(message_payload,
          format: representation_format(message_payload["format"]),
          root: "prompt_message"
        )

      %{
        index: index + 1,
        role: message_payload["role"],
        format: message_payload["format"],
        format_label: format_label(message_payload["format"]),
        layer_id: message_payload["layer_id"],
        layer_version: message_payload["layer_version"],
        tier: message_payload["tier"] || "unavailable",
        token_estimate: message_payload["token_estimate"],
        content_sha256: message_payload["content_sha256"],
        content_sha256_short: short_sha(message_payload["content_sha256"]),
        persistence_policy: message_payload["persistence_policy"] || "unavailable",
        source_metadata: message_payload["source_metadata"],
        representation: representation,
        preview:
          PromptPreview.availability(
            %{
              name: layer["name"] || "unclassified",
              layer_id: layer["layer_id"] || spec_value(spec, :id) || "unregistered",
              tier: layer["tier"] || spec_value(spec, :tier) || "unavailable",
              phase: layer["phase"] || spec_value(spec, :phase) || "shared"
            },
            message_payload
          )
      }
    end)
  end

  defp omitted_layers(metadata, manifest_phase) do
    metadata
    |> get_in(["prompt_window", "omitted_layers"])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.with_index()
    |> Enum.map(fn {row, index} ->
      layer_name = row["layer"] || row["name"] || "unclassified"
      spec = spec_for_layer(%{"name" => layer_name}, manifest_phase)
      format = spec_value(spec, :format) || row["format"] || "unavailable"

      %{
        index: index + 1,
        name: layer_name,
        tier: row["tier"] || spec_value(spec, :tier) || "unavailable",
        role: row["role"] || spec_value(spec, :role) || "unavailable",
        format: format,
        format_label: format_label(format),
        token_estimate: integer(row["token_estimate"]),
        required?: row["required"] == true,
        reason: row["reason"] || "omitted",
        explanation: omitted_explanation(row["reason"], row["required"]),
        selection_state: :omitted
      }
    end)
  end

  defp source_tokens(tokens) when is_map(tokens) do
    tokens
    |> Enum.sort_by(fn {name, _tokens} -> to_string(name) end)
    |> Enum.map(fn {name, tokens} -> %{name: to_string(name), tokens: integer(tokens)} end)
  end

  defp source_tokens(_tokens), do: []

  defp budget(scrubbed, layers, source_tokens, metadata) do
    input_token_estimate = integer(scrubbed["input_token_estimate"])
    source_total = Enum.reduce(source_tokens, 0, &(&2 + &1.tokens))
    layer_total = Enum.reduce(layers, 0, &(&2 + &1.token_estimate))
    prompt_window = metadata["prompt_window"] || %{}
    hard_cap = integer_or_nil(prompt_window["hard_input_cap_tokens"])
    before_window = integer_or_nil(prompt_window["input_token_estimate_before_window"])
    after_window = integer_or_nil(prompt_window["input_token_estimate_after_window"])
    omitted_tokens = integer(prompt_window["omitted_token_estimate"])
    mismatch = input_token_estimate - source_total
    layer_mismatch = input_token_estimate - layer_total

    state =
      cond do
        source_total == 0 and layer_total == 0 and input_token_estimate == 0 ->
          :unavailable

        source_total == input_token_estimate and layer_total == input_token_estimate ->
          :reconciled

        true ->
          :mismatch
      end

    %{
      state: state,
      input_token_estimate: input_token_estimate,
      source_total_tokens: source_total,
      layer_total_tokens: layer_total,
      source_mismatch_tokens: mismatch,
      layer_mismatch_tokens: layer_mismatch,
      hard_input_cap_tokens: hard_cap,
      before_window_tokens: before_window,
      after_window_tokens: after_window,
      omitted_token_estimate: omitted_tokens,
      utilization_percent: utilization_percent(input_token_estimate, hard_cap),
      selected_message_count: integer(prompt_window["selected_message_count"]),
      omitted_count: integer(prompt_window["omitted_count"]),
      policy: prompt_window["policy"] || "unavailable"
    }
  end

  defp source_reconciliation(budget) do
    %{
      state: budget.state,
      input_token_estimate: budget.input_token_estimate,
      source_total_tokens: budget.source_total_tokens,
      layer_total_tokens: budget.layer_total_tokens,
      source_mismatch_tokens: budget.source_mismatch_tokens,
      layer_mismatch_tokens: budget.layer_mismatch_tokens
    }
  end

  defp selected_layer_rows(layers) do
    Enum.map(layers, fn layer ->
      %{
        name: layer.name,
        tier: layer.tier,
        format_label: layer.format_label,
        token_estimate: layer.token_estimate,
        message_count: layer.message_count,
        reason: layer.selection_reason
      }
    end)
  end

  defp format_sources(layers) do
    layers
    |> Enum.group_by(& &1.format_source)
    |> Map.new(fn {source, rows} -> {source, length(rows)} end)
  end

  defp runtime_capabilities(layers) do
    manifests =
      layers
      |> Enum.flat_map(fn layer ->
        layer.messages
        |> List.wrap()
        |> Enum.map(&get_in(&1, [:source_metadata, "capability_manifest"]))
        |> Enum.reject(&(&1 in [nil, %{}]))
      end)

    available_ids =
      manifests |> Enum.flat_map(&(&1["available_capability_ids"] || [])) |> Enum.uniq()

    unavailable_ids =
      manifests
      |> Enum.flat_map(&(&1["currently_unavailable_ids"] || []))
      |> Enum.uniq()

    never_allowed_ids =
      manifests |> Enum.flat_map(&(&1["never_allowed_ids"] || [])) |> Enum.uniq()

    %{
      layer_count: length(manifests),
      current_runtime_note:
        "These are current runtime capabilities, not permanent future feature restrictions.",
      workflow_contracts:
        manifests |> Enum.map(& &1["workflow_contract"]) |> Enum.reject(&is_nil/1) |> Enum.uniq(),
      tool_count:
        manifests
        |> Enum.map(&get_in(&1, ["tool_inventory", "tool_count"]))
        |> Enum.reject(&is_nil/1)
        |> Enum.max(fn -> 0 end),
      available_capability_ids: available_ids,
      currently_unavailable_ids: unavailable_ids,
      never_allowed_ids: never_allowed_ids,
      available_capability_count: length(available_ids),
      currently_unavailable_count: length(unavailable_ids),
      never_allowed_count: length(never_allowed_ids),
      manifest_hashes:
        manifests
        |> Enum.map(&get_in(&1, ["audit", "manifest_sha256"]))
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp raw_safe_metadata(manifest, scrubbed, summary, budget, runtime_capabilities) do
    %{
      manifest: %{
        id: value(manifest, :id, "unpersisted"),
        llm_attempt_id: value(manifest, :llm_attempt_id),
        workflow_phase: value(manifest, :workflow_phase),
        input_message_count: value(manifest, :input_message_count, 0),
        inserted_at: value(manifest, :inserted_at)
      },
      summary: summary,
      budget: source_reconciliation(budget),
      metadata: scrubbed["metadata"] || %{},
      source_tokens: scrubbed["source_tokens"] || %{},
      runtime_capabilities: runtime_capabilities,
      memory_snapshot: scrubbed["memory_snapshot"] || %{},
      summary_snapshot: scrubbed["summary_snapshot"] || %{},
      transcript_range: scrubbed["transcript_range"] || %{},
      recall: scrubbed["recall"] || %{},
      raw_prompt_available?: false,
      prompt_content_reconstructed?: false
    }
  end

  defp spec_for_layer(layer, manifest_phase) do
    with layer_id when is_binary(layer_id) and layer_id != "" <- layer["layer_id"],
         {:ok, spec} <- PromptLayerRegistry.by_id(layer_id) do
      spec
    else
      _other ->
        layer
        |> Map.get("name")
        |> case do
          name when is_binary(name) -> PromptLayerRegistry.for_current_layer(name, manifest_phase)
          _name -> {:error, :not_found}
        end
        |> case do
          {:ok, spec} ->
            spec

          {:error, :not_found} ->
            layer
            |> Map.get("name")
            |> PromptLayerRegistry.by_current_layer()
            |> List.first()
        end
    end
  end

  defp layer_format(layer, spec) do
    spec_value(spec, :format) || layer["format"] || "unavailable"
  end

  defp aggregate_format_label([]), do: "EMPTY"

  defp aggregate_format_label(layers) do
    layers
    |> Enum.map(& &1.format_label)
    |> Enum.reject(&(&1 in ["", "Unavailable"]))
    |> Enum.uniq()
    |> case do
      [] -> "EMPTY"
      [format] -> format
      _formats -> "MIXED"
    end
  end

  defp format_label(format) when is_atom(format), do: format |> Atom.to_string() |> format_label()

  defp format_label(format) when is_binary(format) do
    case String.downcase(format) do
      "xml" -> "XML"
      "json" -> "JSON"
      "json_schema" -> "JSON"
      "text" -> "TEXT"
      "markdown" -> "Markdown"
      "mixed" -> "MIXED"
      "unavailable" -> "Unavailable"
      other -> String.upcase(other)
    end
  end

  defp format_label(_format), do: "Unavailable"

  defp representation_format(format) when is_atom(format),
    do: format |> Atom.to_string() |> representation_format()

  defp representation_format(format) when is_binary(format) do
    case String.downcase(format) do
      "xml" -> :xml
      "text" -> :text
      "markdown" -> :markdown
      _format -> :json
    end
  end

  defp representation_format(_format), do: :json

  defp manifest_phase(manifest, metadata) do
    workflow_phase = value(manifest, :workflow_phase)
    prompt_kind = metadata["prompt_kind"]
    prompt_variant = metadata["prompt_variant"]
    planner_stage = metadata["planner_stage"]

    cond do
      prompt_variant == "terminal_decision" or planner_stage == "terminal_decision" ->
        "terminal_decision"

      prompt_variant == "after_tools" ->
        "planner_after_tools"

      is_binary(prompt_kind) and prompt_kind != "" ->
        prompt_kind

      is_binary(workflow_phase) and workflow_phase != "" ->
        workflow_phase

      true ->
        "shared"
    end
  end

  defp omitted_explanation("required_overflow", _required),
    do: "Required layer exceeded the hard prompt budget and was omitted."

  defp omitted_explanation("optional_overflow", _required),
    do: "Optional layer did not fit inside the remaining prompt budget."

  defp omitted_explanation(reason, true) when is_binary(reason),
    do: "Required layer omitted: #{reason}."

  defp omitted_explanation(reason, _required) when is_binary(reason),
    do: "Layer omitted: #{reason}."

  defp omitted_explanation(_reason, _required), do: "Layer omitted by prompt window policy."

  defp utilization_percent(_value, nil), do: nil
  defp utilization_percent(_value, 0), do: nil

  defp utilization_percent(value, cap) when is_integer(value) and is_integer(cap),
    do: min(100, round(value / cap * 100))

  defp spec_value(nil, _key), do: nil

  defp spec_value(spec, key) do
    case Map.get(spec, key) do
      value when is_atom(value) -> Atom.to_string(value)
      value -> value
    end
  end

  defp integer(value) when is_integer(value) and value >= 0, do: value

  defp integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> integer
      _other -> 0
    end
  end

  defp integer(_value), do: 0

  defp integer_or_nil(nil), do: nil
  defp integer_or_nil(""), do: nil
  defp integer_or_nil(value), do: integer(value)

  defp short_sha(value) when is_binary(value) and value != "", do: String.slice(value, 0, 12)
  defp short_sha(_value), do: "unavailable"

  defp value(map, key, default \\ nil)

  defp value(map, key, default) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, nil} -> Map.get(map, to_string(key), default)
      {:ok, value} -> value
      :error -> Map.get(map, to_string(key), default)
    end
  end
end
