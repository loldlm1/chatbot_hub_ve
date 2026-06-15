defmodule AgenticAssistantPlatformVe.Chat.PromptManifest do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.Message, as: ChatMessage
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @manifest_metadata_keys ~w(
    prompt_kind
    prompt_variant
    planner_stage
    evidence_review_view
    terminal_decision_view
    agent_memory_context_read_only
    planner_memory_write_allowed
    context_assembler
    transcript_window
    context_assembler_version
    prompt_window
    tier_hashes
    runtime_scope
    organization_memory_write_allowed
  )

  def build(messages, opts \\ []) when is_list(messages) do
    metadata = safe_manifest_metadata(Keyword.get(opts, :metadata, %{}))
    phase = manifest_phase(metadata)
    layers = layers(messages, phase)
    tier_hashes = tier_hashes(layers)
    metadata = maybe_put_tier_hashes(metadata, tier_hashes)

    %{
      "layers" => layers,
      "source_tokens" => source_tokens(layers),
      "input_token_estimate" => PromptBudget.messages_tokens(messages),
      "tier_hashes" => tier_hashes,
      "memory_snapshot" => %{},
      "summary_snapshot" => %{},
      "transcript_range" => transcript_range(Keyword.get(opts, :transcript_messages, [])),
      "recall" => recall_snapshot(Keyword.get(opts, :recall_context)),
      "metadata" => metadata
    }
  end

  def rebuild(messages, existing) when is_list(messages) and is_map(existing) do
    existing = scrub(existing)
    phase = manifest_phase(existing["metadata"] || %{})
    layers = layers(messages, phase)
    tier_hashes = tier_hashes(layers)

    existing
    |> Map.put("layers", layers)
    |> Map.put("source_tokens", source_tokens(layers))
    |> Map.put("input_token_estimate", PromptBudget.messages_tokens(messages))
    |> Map.put("tier_hashes", tier_hashes)
    |> Map.update("metadata", maybe_put_tier_hashes(%{}, tier_hashes), fn metadata ->
      maybe_put_tier_hashes(metadata, tier_hashes)
    end)
  end

  def scrub(manifest) when is_map(manifest) do
    metadata = safe_manifest_metadata(manifest["metadata"] || manifest[:metadata] || %{})
    phase = manifest_phase(metadata)
    layers = scrub_layers(manifest["layers"] || manifest[:layers] || [], phase)
    tier_hashes = safe_tier_hashes(manifest["tier_hashes"] || manifest[:tier_hashes], layers)
    metadata = maybe_put_tier_hashes(metadata, tier_hashes)

    %{
      "layers" => layers,
      "source_tokens" =>
        numeric_map(manifest["source_tokens"] || manifest[:source_tokens] || %{}),
      "input_token_estimate" =>
        nonnegative_integer(manifest["input_token_estimate"] || manifest[:input_token_estimate]),
      "tier_hashes" => tier_hashes,
      "memory_snapshot" =>
        safe_metadata(manifest["memory_snapshot"] || manifest[:memory_snapshot] || %{}),
      "summary_snapshot" =>
        safe_metadata(manifest["summary_snapshot"] || manifest[:summary_snapshot] || %{}),
      "transcript_range" =>
        safe_metadata(manifest["transcript_range"] || manifest[:transcript_range] || %{}),
      "recall" => safe_recall(manifest["recall"] || manifest[:recall] || %{}),
      "metadata" => metadata
    }
  end

  def scrub(_manifest), do: scrub(%{})

  def scrub_layers(layers) when is_list(layers) do
    scrub_layers(layers, :shared)
  end

  def scrub_layers(_layers), do: []

  def unsafe_persisted_field_count(value), do: unsafe_persisted_field_count(value, :manifest)

  defp scrub_layers(layers, phase) when is_list(layers) do
    layers
    |> Enum.filter(&is_map/1)
    |> Enum.map(&scrub_layer(&1, phase))
  end

  defp scrub_layers(_layers, _phase), do: []

  defp layers(messages, phase) do
    messages
    |> Enum.map(&message_entry(&1, phase))
    |> Enum.chunk_by(& &1["name"])
    |> Enum.map(fn entries ->
      layer_name = entries |> hd() |> Map.fetch!("name")
      spec = entries |> hd() |> Map.get("spec")

      %{
        "name" => layer_name,
        "layer_id" => spec && spec.id,
        "owner" => spec && spec.owner,
        "phase" => spec && Atom.to_string(spec.phase),
        "tier" => spec && Atom.to_string(spec.tier),
        "format" => spec && Atom.to_string(spec.format),
        "persistence_policy" => spec && Atom.to_string(spec.persistence_policy),
        "messages" => Enum.map(entries, &Map.drop(&1, ["name", "spec", "_content_for_tokens"])),
        "token_estimate" =>
          entries
          |> Enum.map(fn entry -> %{content: entry["_content_for_tokens"]} end)
          |> PromptBudget.messages_tokens()
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()
    end)
  end

  defp message_entry(%LLMMessage{} = message, phase) do
    name = message.metadata["context_layer"] || "unclassified"
    spec = prompt_spec(name, phase)
    token_estimate = PromptBudget.messages_tokens([message])

    %{
      "name" => name,
      "spec" => spec,
      "role" => message.role,
      "content_sha256" => content_hash(message.content),
      "token_estimate" => token_estimate,
      "source_metadata" => safe_message_metadata(message.metadata),
      "_content_for_tokens" => message.content
    }
    |> maybe_put_spec_message_fields(spec)
  end

  defp source_tokens(layers) do
    Enum.reduce(layers, %{}, fn layer, totals ->
      Map.update(totals, layer["name"], layer["token_estimate"], &(&1 + layer["token_estimate"]))
    end)
  end

  defp tier_hashes(layers) when is_list(layers) do
    layers
    |> Enum.group_by(& &1["tier"])
    |> Enum.reduce(%{}, fn
      {tier, tier_layers}, hashes when tier in ["stable", "context", "volatile"] ->
        Map.put(hashes, "#{tier}_hash", tier_hash(tier_layers))

      {_tier, _layers}, hashes ->
        hashes
    end)
  end

  defp tier_hash(layers) do
    layers
    |> Enum.flat_map(fn layer ->
      layer
      |> Map.get("messages", [])
      |> Enum.map(fn message ->
        %{
          "layer" => layer["name"],
          "layer_id" => layer["layer_id"],
          "role" => message["role"],
          "content_sha256" => message["content_sha256"]
        }
      end)
    end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp transcript_range(messages) when is_list(messages) do
    sequences =
      messages
      |> Enum.map(fn
        %ChatMessage{sequence: sequence} -> sequence
        %{sequence: sequence} -> sequence
        _message -> nil
      end)
      |> Enum.reject(&is_nil/1)

    case sequences do
      [] -> %{}
      values -> %{"start_sequence" => Enum.min(values), "end_sequence" => Enum.max(values)}
    end
  end

  defp transcript_range(_messages), do: %{}

  defp recall_snapshot(%{} = recall) do
    fragments = Map.get(recall, :fragments, Map.get(recall, "fragments", []))

    recall
    |> Map.take([:status, :strategy, :enabled, :token_estimate])
    |> Map.new(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Map.put("fragment_count", fragments |> List.wrap() |> length())
    |> maybe_put_recall_fragment_sources(fragments)
  end

  defp recall_snapshot(_recall), do: %{}

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> reject_unsafe_keys()
    |> JSONSanitizer.sanitize()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_manifest_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
    |> Map.take(@manifest_metadata_keys)
    |> safe_metadata()
  end

  defp safe_manifest_metadata(_metadata), do: %{}

  defp safe_value(value) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string()
    |> String.slice(0, 8_000)
  end

  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value

  defp scrub_layer(layer, phase) do
    name = safe_string(layer["name"] || layer[:name] || "unclassified")
    spec = prompt_spec(name, phase)
    format = layer_format(layer, spec)

    %{
      "name" => name,
      "layer_id" => safe_string(layer["layer_id"] || layer[:layer_id] || spec_value(spec, :id)),
      "owner" => safe_string(layer["owner"] || layer[:owner] || spec_value(spec, :owner)),
      "phase" => safe_string(layer["phase"] || layer[:phase] || spec_value(spec, :phase)),
      "tier" => safe_string(layer["tier"] || layer[:tier] || spec_value(spec, :tier)),
      "format" => format,
      "persistence_policy" =>
        safe_string(
          layer["persistence_policy"] || layer[:persistence_policy] ||
            spec_value(spec, :persistence_policy)
        ),
      "token_estimate" => nonnegative_integer(layer["token_estimate"] || layer[:token_estimate]),
      "messages" =>
        scrub_layer_messages(layer["messages"] || layer[:messages] || [], spec, format)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp scrub_layer_messages(messages, spec, layer_format) when is_list(messages) do
    messages
    |> Enum.filter(&is_map/1)
    |> Enum.flat_map(fn message ->
      content_sha256 = safe_hash(message["content_sha256"] || message[:content_sha256])
      source_metadata = source_metadata(message)

      if content_sha256 do
        [
          %{
            "role" => safe_string(message["role"] || message[:role] || "message"),
            "content_sha256" => content_sha256,
            "layer_id" =>
              safe_string(message["layer_id"] || message[:layer_id] || spec_value(spec, :id)),
            "layer_version" =>
              safe_string(
                message["layer_version"] || message[:layer_version] || spec_value(spec, :version)
              ),
            "tier" => safe_string(message["tier"] || message[:tier] || spec_value(spec, :tier)),
            "format" => safe_string(message["format"] || message[:format] || layer_format),
            "persistence_policy" =>
              safe_string(
                message["persistence_policy"] || message[:persistence_policy] ||
                  spec_value(spec, :persistence_policy)
              ),
            "token_estimate" =>
              nonnegative_integer(message["token_estimate"] || message[:token_estimate]),
            "source_metadata" => source_metadata
          }
          |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
          |> Map.new()
        ]
      else
        []
      end
    end)
  end

  defp scrub_layer_messages(_messages, _spec, _layer_format), do: []

  defp layer_format(layer, spec) do
    safe_string(layer["format"] || layer[:format] || spec_value(spec, :format))
  end

  defp spec_value(nil, _key), do: nil

  defp spec_value(spec, key) do
    case Map.get(spec, key) do
      value when is_atom(value) -> Atom.to_string(value)
      value -> value
    end
  end

  defp source_metadata(message) do
    direct_source =
      message
      |> Map.take(["source", :source, "sequence", :sequence, "score", :score])
      |> safe_metadata()

    message
    |> Map.get("source_metadata", Map.get(message, :source_metadata, direct_source))
    |> safe_metadata()
  end

  defp safe_tier_hashes(%{} = hashes, _layers) do
    hashes
    |> Map.take(["stable_hash", "context_hash", "volatile_hash"])
    |> Enum.reject(fn {_key, value} -> safe_hash(value) == nil end)
    |> Map.new(fn {key, value} -> {key, String.downcase(value)} end)
  end

  defp safe_tier_hashes(_hashes, layers), do: tier_hashes(layers)

  defp maybe_put_tier_hashes(metadata, tier_hashes)
       when is_map(metadata) and is_map(tier_hashes) and map_size(tier_hashes) > 0 do
    Map.put(metadata, "tier_hashes", tier_hashes)
  end

  defp maybe_put_tier_hashes(metadata, _tier_hashes) when is_map(metadata), do: metadata

  defp prompt_spec(layer_name, phase) do
    case PromptLayerRegistry.for_current_layer(layer_name, phase) do
      {:ok, spec} ->
        spec

      {:error, :not_found} ->
        layer_name
        |> PromptLayerRegistry.by_current_layer()
        |> List.first()
    end
  end

  defp maybe_put_spec_message_fields(entry, nil), do: entry

  defp maybe_put_spec_message_fields(entry, spec) do
    entry
    |> Map.put("layer_id", spec.id)
    |> Map.put("layer_version", spec.version)
    |> Map.put("tier", Atom.to_string(spec.tier))
    |> Map.put("format", Atom.to_string(spec.format))
    |> Map.put("persistence_policy", Atom.to_string(spec.persistence_policy))
  end

  defp manifest_phase(metadata) when is_map(metadata) do
    prompt_kind = metadata["prompt_kind"] || metadata[:prompt_kind]
    prompt_variant = metadata["prompt_variant"] || metadata[:prompt_variant]
    planner_stage = metadata["planner_stage"] || metadata[:planner_stage]

    cond do
      prompt_variant == "terminal_decision" or planner_stage == "terminal_decision" ->
        :terminal_decision

      prompt_variant == "after_tools" ->
        :planner_after_tools

      prompt_kind == "tool_orchestrator" ->
        :tool_orchestrator

      prompt_kind == "final_answer" ->
        :final_answer

      prompt_kind == "planner" ->
        :planner

      true ->
        :shared
    end
  end

  defp manifest_phase(_metadata), do: :shared

  defp safe_message_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.drop(["context_layer"])
    |> safe_metadata()
  end

  defp safe_message_metadata(_metadata), do: %{}

  defp safe_recall(%{} = recall) do
    recall
    |> Map.drop([
      "fragments",
      :fragments,
      "content",
      :content,
      "content_redacted",
      :content_redacted
    ])
    |> safe_metadata()
  end

  defp safe_recall(_recall), do: %{}

  defp maybe_put_recall_fragment_sources(snapshot, fragments) when is_list(fragments) do
    sources =
      fragments
      |> Enum.map(&recall_fragment_source/1)
      |> Enum.reject(&(&1 == %{}))

    if sources == [], do: snapshot, else: Map.put(snapshot, "fragment_sources", sources)
  end

  defp maybe_put_recall_fragment_sources(snapshot, _fragments), do: snapshot

  defp recall_fragment_source(%{} = fragment) do
    %{
      "sequence" => fragment[:sequence] || fragment["sequence"],
      "role" => fragment[:role] || fragment["role"],
      "score" => fragment[:score] || fragment["score"]
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp recall_fragment_source(_fragment), do: %{}

  defp numeric_map(map) when is_map(map) do
    Map.new(map, fn {key, value} -> {to_string(key), nonnegative_integer(value)} end)
  end

  defp numeric_map(_map), do: %{}

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(value) when is_float(value) and value >= 0, do: round(value)
  defp nonnegative_integer(_value), do: 0

  defp safe_string(nil), do: nil
  defp safe_string(value) when is_atom(value), do: value |> Atom.to_string() |> safe_string()
  defp safe_string(value) when is_binary(value), do: value |> safe_value() |> String.slice(0, 240)
  defp safe_string(value), do: value |> inspect() |> String.slice(0, 240)

  defp safe_hash(hash) when is_binary(hash) do
    if Regex.match?(~r/^[a-f0-9]{64}$/i, hash), do: String.downcase(hash), else: nil
  end

  defp safe_hash(_hash), do: nil

  defp reject_unsafe_keys(map) do
    map
    |> Enum.reject(fn {key, _value} -> unsafe_key?(key) end)
    |> Map.new(fn {key, value} ->
      value =
        cond do
          is_map(value) -> reject_unsafe_keys(value)
          is_list(value) -> Enum.map(value, &reject_unsafe_value/1)
          true -> value
        end

      {to_string(key), value}
    end)
  end

  defp reject_unsafe_value(%{} = value), do: reject_unsafe_keys(value)
  defp reject_unsafe_value(value), do: value

  defp unsafe_key?(key) do
    normalized = JSONSanitizer.normalize_key(key)

    JSONSanitizer.sensitive_key?(normalized) or
      JSONSanitizer.hidden_reasoning_key?(normalized) or
      normalized in [
        "content",
        "content_redacted",
        "prompt",
        "prompts",
        "raw_content",
        "raw_prompt",
        "raw_text",
        "raw_messages",
        "raw_transcript",
        "messages",
        "request",
        "response",
        "request_body",
        "response_body",
        "provider_request",
        "provider_response",
        "provider_request_body",
        "provider_response_body",
        "body",
        "headers",
        "reasoning"
      ]
  end

  defp unsafe_persisted_field_count(%{} = map, context) do
    Enum.reduce(map, 0, fn {key, value}, count ->
      normalized = JSONSanitizer.normalize_key(key)

      cond do
        context == :manifest and normalized == "layers" ->
          count + unsafe_persisted_field_count(value, :layers)

        context == :layer and normalized == "messages" ->
          count + unsafe_persisted_field_count(value, :messages)

        unsafe_key?(normalized) ->
          count + 1

        true ->
          count + unsafe_persisted_field_count(value, :generic)
      end
    end)
  end

  defp unsafe_persisted_field_count(values, :layers) when is_list(values) do
    Enum.reduce(values, 0, &(&2 + unsafe_persisted_field_count(&1, :layer)))
  end

  defp unsafe_persisted_field_count(values, :messages) when is_list(values) do
    Enum.reduce(values, 0, &(&2 + unsafe_persisted_field_count(&1, :message)))
  end

  defp unsafe_persisted_field_count(values, context) when is_list(values) do
    Enum.reduce(values, 0, &(&2 + unsafe_persisted_field_count(&1, context)))
  end

  defp unsafe_persisted_field_count(_value, _context), do: 0

  defp content_hash(content) when is_binary(content) do
    content
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp content_hash(_content), do: nil
end
