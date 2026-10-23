defmodule AgenticAssistantPlatformVe.AgentMemory.Prompts.MemoryValidator do
  @moduledoc """
  Builds LLM requests for semantic validation of candidate AgentMemory products.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryValidationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Request
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_max_output_tokens 900

  def policy_hash do
    :crypto.hash(
      :sha256,
      system_prompt() <> Jason.encode!(MemoryValidationContract.response_format())
    )
  end

  def build_request(
        %Scope{} = scope,
        %MemorySession{} = memory_session,
        candidates,
        events,
        opts \\ []
      ) do
    candidate_refs = candidate_refs(candidates)
    event_refs = event_refs(events)
    candidate_refs_for_prompt = candidate_refs_for_prompt(candidates)

    messages = [
      Message.new!("system", system_prompt()),
      Message.new!("user", user_prompt(candidate_refs_for_prompt, event_refs))
    ]

    Request.new(scope, %{
      session_public_id: memory_session.session_key,
      messages: messages,
      max_output_tokens: max_output_tokens(opts),
      metadata: %{
        "agent_memory_task" => "memory_validation",
        "workflow_phase" => "memory_validation",
        "structured_outputs" => true,
        "response_format" => MemoryValidationContract.response_format(),
        "memory_validation_candidate_refs" => candidate_refs,
        "memory_validation_candidates" => candidate_refs_for_prompt,
        "memory_event_refs" => event_refs,
        "input_token_estimate" => input_token_estimate(candidate_refs_for_prompt, event_refs),
        "schema_name" => MemoryValidationContract.schema_name(),
        "schema_version" => MemoryValidationContract.schema_version()
      }
    })
  end

  def input_hash(candidates, events) do
    %{
      "candidate_refs" => candidate_refs_for_prompt(candidates),
      "event_refs" => event_refs(events)
    }
    |> Jason.encode!()
    |> then(fn encoded -> :crypto.hash(:sha256, encoded) end)
  end

  def source_event_ids(candidates) do
    candidates
    |> Enum.flat_map(&List.wrap(&1["source_event_ids"]))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  def source_message_ids(candidates) do
    candidates
    |> Enum.flat_map(&List.wrap(&1["source_message_ids"]))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  def source_start_sequence(candidates) do
    candidates
    |> Enum.map(& &1["source_start_sequence"])
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  def source_end_sequence(candidates) do
    candidates
    |> Enum.map(& &1["source_end_sequence"])
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  def candidate_refs(candidates), do: Enum.map(candidates, & &1["candidate_ref"])

  def candidate_refs_for_prompt(candidates) do
    Enum.map(candidates, fn candidate ->
      %{
        "candidate_ref" => candidate["candidate_ref"],
        "category" => candidate["category"],
        "product_type" => candidate["product_type"],
        "risk_category" => candidate["risk_category"],
        "content" => candidate["content"],
        "source_event_ids" => candidate["source_event_ids"],
        "source_message_ids" => candidate["source_message_ids"]
      }
      |> maybe_put("level", candidate["level"])
      |> maybe_put("conclusion_type", candidate["conclusion_type"])
      |> maybe_put("entry_type", candidate["entry_type"])
    end)
  end

  def event_refs(events) when is_list(events) do
    Enum.map(events, fn %Event{} = event ->
      %{
        "event_id" => event.id,
        "event_type" => event.event_type,
        "role" => event.role,
        "content_redacted" => event.content_redacted || "",
        "source_message_ids" => List.wrap(event.source_message_ids),
        "source_start_sequence" => event.source_start_sequence,
        "source_end_sequence" => event.source_end_sequence
      }
    end)
  end

  def input_token_estimate(candidates, event_refs) do
    %{"candidates" => candidates, "events" => event_refs}
    |> Jason.encode!()
    |> PromptBudget.estimate_tokens()
    |> Kernel.+(360)
  end

  defp system_prompt do
    """
    <agent_memory_validator>
      <purpose>Judge whether each existing candidate memory item is supported by cited redacted events.</purpose>
      <privacy>
        Use only provided redacted events and candidate refs.
        Do not create, rewrite, summarize, or repair memory content.
        Return only validation decisions for existing candidate_ref values.
      </privacy>
      <statuses>
        supported: candidate is directly supported by cited events.
        unsupported: candidate introduces topic drift or unsupported facts.
        contradicted: candidate conflicts with cited events.
        stale: candidate was true earlier but should not be active.
        ambiguous: cited events do not provide enough evidence.
      </statuses>
      <high_risk_categories>
        topic_change, durable_preference, contradiction, commitment, current_intent, negative_finding
      </high_risk_categories>
    </agent_memory_validator>
    """
  end

  defp user_prompt(candidates, event_refs) do
    """
    <memory_validation_request>
      <candidates_json>
    #{Jason.encode!(candidates)}
      </candidates_json>
      <events_json>
    #{Jason.encode!(event_refs)}
      </events_json>
    </memory_validation_request>
    """
  end

  defp max_output_tokens(opts) do
    opts
    |> Keyword.get(:max_output_tokens)
    |> positive_integer(config_value(:max_output_tokens, @default_max_output_tokens))
  end

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:validation, [])
    |> Keyword.get(key, default)
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default
end
