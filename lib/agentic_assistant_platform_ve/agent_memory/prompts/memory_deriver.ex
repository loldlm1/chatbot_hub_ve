defmodule AgenticAssistantPlatformVe.AgentMemory.Prompts.MemoryDeriver do
  @moduledoc """
  Builds token-bounded LLM requests for AgentMemory derivation.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Request
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_max_events 24
  @default_max_input_tokens 1_800
  @default_max_output_tokens 900
  @prompt_overhead_tokens 420

  def build_request(%Scope{} = scope, %MemorySession{} = memory_session, events, opts \\ []) do
    selected_events = select_events(events, opts)
    event_refs = event_refs(selected_events)

    messages = [
      Message.new!("system", system_prompt()),
      Message.new!("user", user_prompt(event_refs))
    ]

    Request.new(scope, %{
      session_public_id: memory_session.session_key,
      messages: messages,
      max_output_tokens: max_output_tokens(opts),
      metadata: %{
        "agent_memory_task" => "memory_derivation",
        "workflow_phase" => "memory_derivation",
        "structured_outputs" => true,
        "response_format" => MemoryDerivationContract.response_format(),
        "memory_event_refs" => event_refs,
        "source_event_ids" => source_event_ids(selected_events),
        "source_message_ids" => source_message_ids(selected_events),
        "input_token_estimate" => input_token_estimate(event_refs),
        "schema_name" => MemoryDerivationContract.schema_name(),
        "schema_version" => MemoryDerivationContract.schema_version()
      }
    })
  end

  def select_events(events, opts \\ []) when is_list(events) do
    max_events = max_events(opts)
    event_budget = max(max_input_tokens(opts) - @prompt_overhead_tokens, 80)

    events
    |> Enum.take(max_events)
    |> Enum.reduce_while({[], 0}, fn event, {selected, tokens_used} ->
      event_tokens = event_token_estimate(event)

      cond do
        selected == [] ->
          {:cont,
           {[truncate_event(event, event_budget) | selected], min(event_tokens, event_budget)}}

        tokens_used + event_tokens <= event_budget ->
          {:cont, {[event | selected], tokens_used + event_tokens}}

        true ->
          {:halt, {selected, tokens_used}}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  def selected_metadata(events) when is_list(events) do
    %{
      "source_event_count" => length(events),
      "source_event_ids" => source_event_ids(events),
      "source_message_ids" => source_message_ids(events),
      "source_start_sequence" => source_start_sequence(events),
      "source_end_sequence" => source_end_sequence(events),
      "input_hash" => input_hash(events)
    }
  end

  def input_hash(events) when is_list(events) do
    events
    |> event_refs()
    |> Jason.encode!()
    |> then(fn encoded -> :crypto.hash(:sha256, encoded) end)
  end

  def event_refs(events) when is_list(events) do
    Enum.map(events, &event_ref/1)
  end

  def input_token_estimate(event_refs) do
    event_refs
    |> Jason.encode!()
    |> PromptBudget.estimate_tokens()
    |> Kernel.+(@prompt_overhead_tokens)
  end

  def source_event_ids(events),
    do: events |> Enum.map(& &1.id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  def source_message_ids(events) do
    events
    |> Enum.flat_map(&List.wrap(&1.source_message_ids))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  def source_start_sequence(events) do
    events
    |> Enum.map(& &1.source_start_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  def source_end_sequence(events) do
    events
    |> Enum.map(& &1.source_end_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  defp system_prompt do
    """
    <agent_memory_deriver>
      <purpose>Derive candidate memory items from redacted chat events.</purpose>
      <privacy>
        Use only provided redacted event content and safe metadata.
        Do not infer private identifiers hidden by redaction markers.
        Do not include raw prompts, provider payloads, credentials, headers, or tokens.
      </privacy>
      <boundaries>
        Return only the strict JSON schema requested by response_format.
        Do not include planner fields, next actions, answer text, tool objectives,
        workflow phases, memory_patch, or final assistant responses.
        Candidate outputs are not accepted memory. They require later validation.
      </boundaries>
      <provenance>
        Every item must include non-empty source_event_ids and source_message_ids.
        User-stated facts go in observations with observation_type user_stated.
        Assistant promises go only in assistant_commitments.
      </provenance>
    </agent_memory_deriver>
    """
  end

  defp user_prompt(event_refs) do
    """
    <memory_derivation_request>
      <events_json>
    #{Jason.encode!(event_refs)}
      </events_json>
    </memory_derivation_request>
    """
  end

  defp event_ref(%Event{} = event) do
    %{
      "event_id" => event.id,
      "event_type" => event.event_type,
      "role" => event.role,
      "content_redacted" => event.content_redacted || "",
      "source_message_ids" => List.wrap(event.source_message_ids),
      "source_start_sequence" => event.source_start_sequence,
      "source_end_sequence" => event.source_end_sequence
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp truncate_event(%Event{} = event, event_budget) do
    character_budget = PromptBudget.token_to_character_budget(event_budget)
    %{event | content_redacted: String.slice(event.content_redacted || "", 0, character_budget)}
  end

  defp event_token_estimate(%Event{} = event) do
    event
    |> event_ref()
    |> Jason.encode!()
    |> PromptBudget.estimate_tokens()
  end

  defp max_events(opts) do
    opts
    |> Keyword.get(:max_events)
    |> positive_integer(config_value(:max_events, @default_max_events))
  end

  defp max_input_tokens(opts) do
    opts
    |> Keyword.get(:max_input_tokens)
    |> positive_integer(config_value(:max_input_tokens, @default_max_input_tokens))
  end

  defp max_output_tokens(opts) do
    opts
    |> Keyword.get(:max_output_tokens)
    |> positive_integer(config_value(:max_output_tokens, @default_max_output_tokens))
  end

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:derivation, [])
    |> Keyword.get(key, default)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default
end
