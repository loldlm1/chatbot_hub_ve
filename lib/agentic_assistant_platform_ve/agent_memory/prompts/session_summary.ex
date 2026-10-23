defmodule AgenticAssistantPlatformVe.AgentMemory.Prompts.SessionSummary do
  @moduledoc """
  Deterministic prompt payload and rendering helpers for AgentMemory summaries.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  @max_summary_chars 7_500
  @max_source_chars 3_500

  def payload(previous_summary, events, observations, conclusions) do
    %{
      "previous_summary" => previous_summary_ref(previous_summary),
      "events" => Enum.map(events, &event_ref/1),
      "observations" => Enum.map(observations, &observation_ref/1),
      "conclusions" => Enum.map(conclusions, &conclusion_ref/1)
    }
  end

  def render("short", payload) do
    payload
    |> source_fragments()
    |> Enum.take(-6)
    |> Enum.join(" ")
    |> prefix("Referencia corta de memoria")
    |> redact_and_bound()
  end

  def render("long", payload) do
    [
      get_in(payload, ["previous_summary", "content_redacted"]),
      payload |> source_fragments() |> Enum.join(" ")
    ]
    |> Enum.reject(&blank?/1)
    |> Enum.join(" ")
    |> prefix("Referencia larga de memoria")
    |> redact_and_bound()
  end

  def render("current_state", payload) do
    payload
    |> current_state_fragment()
    |> prefix("Referencia de estado conversacional previo")
    |> redact_and_bound()
  end

  def token_estimate(content), do: PromptBudget.estimate_tokens(content)

  def input_hash(payload) do
    payload
    |> Jason.encode!()
    |> then(fn encoded -> :crypto.hash(:sha256, encoded) end)
  end

  defp previous_summary_ref(%SessionSummary{} = summary) do
    %{
      "summary_id" => summary.id,
      "summary_type" => summary.summary_type,
      "content_redacted" => summary.content_redacted,
      "source_start_sequence" => summary.source_start_sequence,
      "source_end_sequence" => summary.source_end_sequence
    }
  end

  defp previous_summary_ref(_summary), do: %{}

  defp event_ref(%Event{} = event) do
    %{
      "event_id" => event.id,
      "event_type" => event.event_type,
      "role" => event.role,
      "content_redacted" => event.content_redacted,
      "source_message_ids" => event.source_message_ids,
      "source_start_sequence" => event.source_start_sequence,
      "source_end_sequence" => event.source_end_sequence
    }
  end

  defp observation_ref(%Observation{} = observation) do
    %{
      "observation_id" => observation.id,
      "level" => observation.level,
      "content" => observation.content,
      "confidence" => observation.confidence,
      "source_event_ids" => observation.source_event_ids,
      "source_message_ids" => observation.source_message_ids,
      "source_start_sequence" => observation.source_start_sequence,
      "source_end_sequence" => observation.source_end_sequence
    }
  end

  defp conclusion_ref(%Conclusion{} = conclusion) do
    %{
      "conclusion_id" => conclusion.id,
      "conclusion_type" => conclusion.conclusion_type,
      "content" => conclusion.content,
      "confidence" => conclusion.confidence,
      "source_event_ids" => conclusion.source_event_ids,
      "source_message_ids" => conclusion.source_message_ids,
      "source_start_sequence" => conclusion.source_start_sequence,
      "source_end_sequence" => conclusion.source_end_sequence
    }
  end

  defp source_fragments(payload) do
    payload
    |> Map.take(["events", "observations", "conclusions"])
    |> Map.values()
    |> List.flatten()
    |> Enum.map(&source_fragment/1)
    |> Enum.reject(&blank?/1)
  end

  defp source_fragment(%{"content_redacted" => content}) when is_binary(content), do: content
  defp source_fragment(%{"content" => content}) when is_binary(content), do: content
  defp source_fragment(_source), do: nil

  defp current_state_fragment(payload) do
    conclusion =
      payload
      |> Map.get("conclusions", [])
      |> Enum.find(&(&1["conclusion_type"] == "current_state"))

    observation =
      payload
      |> Map.get("observations", [])
      |> List.last()

    event =
      payload
      |> Map.get("events", [])
      |> List.last()

    source_fragment(conclusion || observation || event || %{}) || "Sin cambios recientes."
  end

  defp prefix("", label), do: "#{label}: sin contexto suficiente."
  defp prefix(text, label), do: "#{label}: #{text}"

  defp redact_and_bound(content) do
    content
    |> to_string()
    |> String.slice(0, @max_source_chars)
    |> Redactor.redact()
    |> elem(0)
    |> String.slice(0, @max_summary_chars)
  end

  defp blank?(value), do: not is_binary(value) or String.trim(value) == ""
end
