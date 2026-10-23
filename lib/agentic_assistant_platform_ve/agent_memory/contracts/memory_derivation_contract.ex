defmodule AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract do
  @moduledoc """
  Strict structured-output contract for LLM-backed memory derivation.

  The contract accepts only candidate memory facts and provenance. It rejects
  planner/workflow fields so memory derivation cannot steer the next assistant
  attempt directly.
  """

  @schema_name "agent_memory.memory_derivation"
  @schema_version 1

  @root_keys ~w(
    observations
    assistant_commitments
    negative_findings
    candidate_conclusions
    peer_card_entries
    contradictions
  )

  @planner_keys ~w(
    answer_text
    catalog_intent
    evidence_gap
    final_answer
    memory_patch
    next_action
    next_llm_attempt
    normalized_query
    planner_state
    system_prompt
    tool_objective
    turn_action
    workflow_action
    workflow_phase
  )

  @confidence_values ~w(low medium high certain)
  @conclusion_types ~w(deductive inductive abductive contradiction current_state)
  @peer_card_entry_types ~w(identity preference trait instruction)

  @content_max_length 1_000

  def schema_name, do: @schema_name
  def schema_version, do: @schema_version
  def root_keys, do: @root_keys

  def schema_hash do
    :crypto.hash(:sha256, Jason.encode!(schema()))
  end

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "agent_memory_derivation_v1",
        "strict" => true,
        "schema" => wire_schema()
      }
    }
  end

  # Domain identifiers and parser hashes remain stable. The strict wire shape
  # declares only each category's meaningful fields and makes optional ranges
  # explicitly nullable, so both provider renderers preserve the same contract.
  def wire_schema do
    schema()
    |> Map.update!("properties", fn categories ->
      Map.new(categories, fn {category, array} ->
        item = array["items"]
        ranges = ~w(source_start_sequence source_end_sequence)
        properties = Map.take(item["properties"], item["required"] ++ ranges)

        properties =
          Enum.reduce(ranges, properties, fn key, acc ->
            Map.update!(acc, key, &Map.put(&1, "type", ["integer", "null"]))
          end)

        item =
          item |> Map.put("properties", properties) |> Map.put("required", Map.keys(properties))

        {category, Map.put(array, "items", item)}
      end)
    end)
    |> then(fn root -> Map.put(root, "required", Map.keys(root["properties"])) end)
  end

  def schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => @root_keys,
      "properties" => %{
        "observations" =>
          array_schema(item_schema(["observation_type", "level", "content", "confidence"])),
        "assistant_commitments" => array_schema(item_schema(["content", "confidence"])),
        "negative_findings" =>
          array_schema(item_schema(["finding_type", "content", "confidence"])),
        "candidate_conclusions" =>
          array_schema(item_schema(["conclusion_type", "content", "confidence"])),
        "peer_card_entries" => array_schema(item_schema(["entry_type", "content", "confidence"])),
        "contradictions" =>
          array_schema(
            item_schema([
              "content",
              "previous_claim",
              "corrected_claim",
              "confidence"
            ])
          )
      }
    }
  end

  def parse(content) when is_binary(content) do
    with {:ok, decoded} <- Jason.decode(content) do
      parse(decoded)
    else
      {:error, _error} -> {:error, {:invalid_json, @schema_name}}
    end
  end

  def parse(%{} = decoded) do
    with :ok <- reject_forbidden_keys(decoded),
         :ok <- validate_root_keys(decoded),
         {:ok, observations} <- validate_items(decoded["observations"], &validate_observation/1),
         {:ok, commitments} <-
           validate_items(decoded["assistant_commitments"], &validate_assistant_commitment/1),
         {:ok, negative_findings} <-
           validate_items(decoded["negative_findings"], &validate_negative_finding/1),
         {:ok, conclusions} <-
           validate_items(decoded["candidate_conclusions"], &validate_candidate_conclusion/1),
         {:ok, peer_cards} <-
           validate_items(decoded["peer_card_entries"], &validate_peer_card_entry/1),
         {:ok, contradictions} <-
           validate_items(decoded["contradictions"], &validate_contradiction/1) do
      {:ok,
       %{
         "schema_name" => @schema_name,
         "schema_version" => @schema_version,
         "observations" => observations,
         "assistant_commitments" => commitments,
         "negative_findings" => negative_findings,
         "candidate_conclusions" => conclusions,
         "peer_card_entries" => peer_cards,
         "contradictions" => contradictions
       }}
    end
  end

  def parse(_decoded), do: {:error, {:invalid_root, @schema_name}}

  defp validate_observation(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(observation_type level content confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         :ok <- require_value(item, "observation_type", "user_stated"),
         :ok <- require_value(item, "level", "explicit"),
         {:ok, common} <- validate_common_item(item) do
      {:ok,
       common
       |> Map.put("observation_type", "user_stated")
       |> Map.put("level", "explicit")}
    end
  end

  defp validate_observation(_item), do: {:error, {:invalid_item, "observations"}}

  defp validate_assistant_commitment(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(content confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         {:ok, common} <- validate_common_item(item) do
      {:ok, common}
    end
  end

  defp validate_assistant_commitment(_item),
    do: {:error, {:invalid_item, "assistant_commitments"}}

  defp validate_negative_finding(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(finding_type content confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         {:ok, finding_type} <- validate_optional_string(item, "finding_type", 80),
         {:ok, common} <- validate_common_item(item) do
      {:ok, maybe_put(common, "finding_type", finding_type)}
    end
  end

  defp validate_negative_finding(_item), do: {:error, {:invalid_item, "negative_findings"}}

  defp validate_candidate_conclusion(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(conclusion_type content confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         {:ok, conclusion_type} <-
           validate_required_enum(item, "conclusion_type", @conclusion_types),
         {:ok, common} <- validate_common_item(item) do
      {:ok, Map.put(common, "conclusion_type", conclusion_type)}
    end
  end

  defp validate_candidate_conclusion(_item),
    do: {:error, {:invalid_item, "candidate_conclusions"}}

  defp validate_peer_card_entry(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(entry_type content confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         {:ok, entry_type} <- validate_required_enum(item, "entry_type", @peer_card_entry_types),
         {:ok, common} <- validate_common_item(item) do
      {:ok, Map.put(common, "entry_type", entry_type)}
    end
  end

  defp validate_peer_card_entry(_item), do: {:error, {:invalid_item, "peer_card_entries"}}

  defp validate_contradiction(%{} = item) do
    with :ok <-
           validate_allowed_item_keys(
             item,
             ~w(content previous_claim corrected_claim confidence source_event_ids source_message_ids source_start_sequence source_end_sequence)
           ),
         {:ok, previous_claim} <-
           validate_optional_string(item, "previous_claim", @content_max_length),
         {:ok, corrected_claim} <-
           validate_optional_string(item, "corrected_claim", @content_max_length),
         {:ok, common} <- validate_common_item(item) do
      {:ok,
       common
       |> maybe_put("previous_claim", previous_claim)
       |> maybe_put("corrected_claim", corrected_claim)}
    end
  end

  defp validate_contradiction(_item), do: {:error, {:invalid_item, "contradictions"}}

  defp validate_common_item(item) do
    with {:ok, content} <- validate_required_string(item, "content", @content_max_length),
         {:ok, confidence} <- validate_required_enum(item, "confidence", @confidence_values),
         {:ok, source_event_ids} <- validate_source_ids(item, "source_event_ids"),
         {:ok, source_message_ids} <- validate_source_ids(item, "source_message_ids"),
         {:ok, source_range} <- validate_source_range(item) do
      {:ok,
       %{
         "content" => content,
         "confidence" => confidence,
         "source_event_ids" => source_event_ids,
         "source_message_ids" => source_message_ids
       }
       |> Map.merge(source_range)}
    end
  end

  defp validate_root_keys(decoded) do
    keys = Map.keys(decoded)
    missing_keys = @root_keys -- keys
    unknown_keys = keys -- @root_keys

    cond do
      missing_keys != [] ->
        {:error, {:missing_root_keys, missing_keys}}

      unknown_keys == [] ->
        :ok

      true ->
        {:error, {:unknown_root_keys, unknown_keys}}
    end
  end

  defp validate_items(items, validator) when is_list(items) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case validator.(item) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, normalized} -> {:ok, Enum.reverse(normalized)}
      error -> error
    end
  end

  defp validate_items(_items, _validator), do: {:error, {:invalid_items, @schema_name}}

  defp validate_allowed_item_keys(item, allowed_keys) do
    keys = Map.keys(item)
    planner_keys = Enum.filter(keys, &(&1 in @planner_keys))
    unknown_keys = keys -- allowed_keys

    cond do
      planner_keys != [] ->
        {:error, {:planner_fields_forbidden, planner_keys}}

      unknown_keys == [] ->
        :ok

      true ->
        {:error, {:unknown_item_keys, unknown_keys}}
    end
  end

  defp reject_forbidden_keys(value), do: reject_forbidden_keys(value, [])

  defp reject_forbidden_keys(%{} = value, path) do
    Enum.reduce_while(value, :ok, fn {key, nested}, :ok ->
      key = to_string(key)

      if key in @planner_keys do
        {:halt, {:error, {:planner_fields_forbidden, Enum.reverse([key | path])}}}
      else
        case reject_forbidden_keys(nested, [key | path]) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end
    end)
  end

  defp reject_forbidden_keys(values, path) when is_list(values) do
    values
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {value, index}, :ok ->
      case reject_forbidden_keys(value, [to_string(index) | path]) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp reject_forbidden_keys(_value, _path), do: :ok

  defp require_value(item, key, expected) do
    case item[key] do
      ^expected -> :ok
      _value -> {:error, {:invalid_required_value, key, expected}}
    end
  end

  defp validate_required_string(item, key, max_length) do
    case item[key] do
      value when is_binary(value) ->
        value = String.trim(value)

        if value != "" and String.length(value) <= max_length do
          {:ok, value}
        else
          {:error, {:invalid_string, key}}
        end

      _value ->
        {:error, {:invalid_string, key}}
    end
  end

  defp validate_optional_string(item, key, max_length) do
    case item[key] do
      nil -> {:ok, nil}
      value when is_binary(value) -> validate_required_string(item, key, max_length)
      _value -> {:error, {:invalid_string, key}}
    end
  end

  defp validate_required_enum(item, key, allowed) do
    case item[key] do
      value when is_binary(value) ->
        if value in allowed do
          {:ok, value}
        else
          {:error, {:invalid_enum, key}}
        end

      _value ->
        {:error, {:invalid_enum, key}}
    end
  end

  defp validate_source_ids(item, key) do
    case item[key] do
      values when is_list(values) ->
        if values != [] and Enum.all?(values, &positive_integer?/1) do
          {:ok, Enum.uniq(values)}
        else
          {:error, {:source_references_required, key}}
        end

      _value ->
        {:error, {:source_references_required, key}}
    end
  end

  defp validate_source_range(item) do
    case {item["source_start_sequence"], item["source_end_sequence"]} do
      {nil, nil} ->
        {:ok, %{}}

      {start_sequence, end_sequence}
      when is_integer(start_sequence) and is_integer(end_sequence) and start_sequence > 0 and
             end_sequence >= start_sequence ->
        {:ok,
         %{
           "source_start_sequence" => start_sequence,
           "source_end_sequence" => end_sequence
         }}

      _value ->
        {:error, :invalid_source_range}
    end
  end

  defp item_schema(required_fields) do
    required = required_fields ++ ["source_event_ids", "source_message_ids"]

    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => required,
      "properties" => %{
        "observation_type" => %{"type" => "string", "enum" => ["user_stated"]},
        "level" => %{"type" => "string", "enum" => ["explicit"]},
        "finding_type" => %{"type" => "string"},
        "conclusion_type" => %{"type" => "string", "enum" => @conclusion_types},
        "entry_type" => %{"type" => "string", "enum" => @peer_card_entry_types},
        "content" => %{"type" => "string", "maxLength" => @content_max_length},
        "previous_claim" => %{"type" => "string", "maxLength" => @content_max_length},
        "corrected_claim" => %{"type" => "string", "maxLength" => @content_max_length},
        "confidence" => %{"type" => "string", "enum" => @confidence_values},
        "source_event_ids" => source_ids_schema(),
        "source_message_ids" => source_ids_schema(),
        "source_start_sequence" => %{"type" => "integer", "minimum" => 1},
        "source_end_sequence" => %{"type" => "integer", "minimum" => 1}
      }
    }
  end

  defp array_schema(item_schema),
    do: %{"type" => "array", "items" => item_schema, "maxItems" => 25}

  defp source_ids_schema do
    %{
      "type" => "array",
      "items" => %{"type" => "integer", "minimum" => 1},
      "minItems" => 1,
      "maxItems" => 25
    }
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp positive_integer?(value), do: is_integer(value) and value > 0
end
