defmodule ChatbotHubVe.AgentMemory.Contracts.MemoryValidationContract do
  @moduledoc """
  Strict structured-output contract for semantic memory validation.

  Validation attempts judge existing candidate refs only. They cannot create new
  memory content or rewrite candidate content.
  """

  @schema_name "agent_memory.memory_validation"
  @schema_version 1

  @statuses ~w(supported unsupported contradicted stale ambiguous)
  @risk_categories ~w(
    topic_change
    durable_preference
    contradiction
    commitment
    current_intent
    negative_finding
  )

  @forbidden_content_keys MapSet.new(~w(
    accepted_content
    candidate_content
    content
    corrected_content
    memory
    memory_content
    new_memory
    rewritten_content
    summary
  ))

  def schema_name, do: @schema_name
  def schema_version, do: @schema_version
  def statuses, do: @statuses
  def risk_categories, do: @risk_categories

  def schema_hash do
    :crypto.hash(:sha256, Jason.encode!(schema()))
  end

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => @schema_name,
        "strict" => true,
        "schema" => schema()
      }
    }
  end

  def schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["decisions"],
      "properties" => %{
        "decisions" => %{
          "type" => "array",
          "maxItems" => 100,
          "items" => %{
            "type" => "object",
            "additionalProperties" => false,
            "required" => [
              "candidate_ref",
              "status",
              "risk_category",
              "reason",
              "source_event_ids",
              "source_message_ids"
            ],
            "properties" => %{
              "candidate_ref" => %{"type" => "string"},
              "status" => %{"type" => "string", "enum" => @statuses},
              "risk_category" => %{"type" => "string", "enum" => @risk_categories},
              "reason" => %{"type" => "string", "maxLength" => 240},
              "source_event_ids" => source_ids_schema(),
              "source_message_ids" => source_ids_schema()
            }
          }
        }
      }
    }
  end

  def parse(content, candidate_refs \\ nil)

  def parse(content, candidate_refs) when is_binary(content) do
    with {:ok, decoded} <- Jason.decode(content) do
      parse(decoded, candidate_refs)
    else
      {:error, _error} -> {:error, {:invalid_json, @schema_name}}
    end
  end

  def parse(%{} = decoded, candidate_refs) do
    with :ok <- reject_forbidden_content_keys(decoded),
         :ok <- validate_root_keys(decoded),
         {:ok, decisions} <- validate_decisions(decoded["decisions"], candidate_refs) do
      {:ok,
       %{
         "schema_name" => @schema_name,
         "schema_version" => @schema_version,
         "decisions" => decisions
       }}
    end
  end

  def parse(_decoded, _candidate_refs), do: {:error, {:invalid_root, @schema_name}}

  defp validate_root_keys(decoded) do
    case Map.keys(decoded) do
      ["decisions"] -> :ok
      keys -> {:error, {:invalid_root_keys, keys}}
    end
  end

  defp validate_decisions(decisions, candidate_refs) when is_list(decisions) do
    allowed_refs =
      case candidate_refs do
        refs when is_list(refs) -> MapSet.new(refs)
        _refs -> nil
      end

    decisions
    |> Enum.reduce_while({:ok, []}, fn decision, {:ok, acc} ->
      case validate_decision(decision, allowed_refs) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, normalized} -> {:ok, Enum.reverse(normalized)}
      error -> error
    end
  end

  defp validate_decisions(_decisions, _candidate_refs),
    do: {:error, {:invalid_decisions, @schema_name}}

  defp validate_decision(%{} = decision, allowed_refs) do
    with :ok <-
           validate_allowed_keys(
             decision,
             ~w(candidate_ref status risk_category reason source_event_ids source_message_ids)
           ),
         {:ok, candidate_ref} <- required_string(decision, "candidate_ref", 160),
         :ok <- validate_candidate_ref(candidate_ref, allowed_refs),
         {:ok, status} <- required_enum(decision, "status", @statuses),
         {:ok, risk_category} <- required_enum(decision, "risk_category", @risk_categories),
         {:ok, reason} <- required_string(decision, "reason", 240),
         {:ok, source_event_ids} <- source_ids(decision, "source_event_ids"),
         {:ok, source_message_ids} <- source_ids(decision, "source_message_ids") do
      {:ok,
       %{
         "candidate_ref" => candidate_ref,
         "status" => status,
         "risk_category" => risk_category,
         "reason" => reason,
         "source_event_ids" => source_event_ids,
         "source_message_ids" => source_message_ids
       }}
    end
  end

  defp validate_decision(_decision, _allowed_refs),
    do: {:error, {:invalid_decision, @schema_name}}

  defp validate_allowed_keys(map, allowed_keys) do
    keys = map |> Map.keys() |> MapSet.new()
    allowed = MapSet.new(allowed_keys)

    cond do
      not MapSet.disjoint?(keys, @forbidden_content_keys) ->
        {:error,
         {:memory_content_forbidden,
          keys |> MapSet.intersection(@forbidden_content_keys) |> MapSet.to_list()}}

      MapSet.subset?(keys, allowed) ->
        :ok

      true ->
        {:error, {:unknown_decision_keys, keys |> MapSet.difference(allowed) |> MapSet.to_list()}}
    end
  end

  defp reject_forbidden_content_keys(value), do: reject_forbidden_content_keys(value, [])

  defp reject_forbidden_content_keys(%{} = value, path) do
    Enum.reduce_while(value, :ok, fn {key, nested}, :ok ->
      key = to_string(key)

      if MapSet.member?(@forbidden_content_keys, key) do
        {:halt, {:error, {:memory_content_forbidden, Enum.reverse([key | path])}}}
      else
        case reject_forbidden_content_keys(nested, [key | path]) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end
    end)
  end

  defp reject_forbidden_content_keys(values, path) when is_list(values) do
    values
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {value, index}, :ok ->
      case reject_forbidden_content_keys(value, [to_string(index) | path]) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp reject_forbidden_content_keys(_value, _path), do: :ok

  defp validate_candidate_ref(_candidate_ref, nil), do: :ok

  defp validate_candidate_ref(candidate_ref, allowed_refs) do
    if MapSet.member?(allowed_refs, candidate_ref) do
      :ok
    else
      {:error, {:unknown_candidate_ref, candidate_ref}}
    end
  end

  defp required_string(map, key, max_length) do
    case map[key] do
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

  defp required_enum(map, key, allowed) do
    case map[key] do
      value when is_binary(value) ->
        if value in allowed, do: {:ok, value}, else: {:error, {:invalid_enum, key}}

      _value ->
        {:error, {:invalid_enum, key}}
    end
  end

  defp source_ids(map, key) do
    case map[key] do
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

  defp source_ids_schema do
    %{
      "type" => "array",
      "items" => %{"type" => "integer", "minimum" => 1},
      "minItems" => 1,
      "maxItems" => 25
    }
  end

  defp positive_integer?(value), do: is_integer(value) and value > 0
end
