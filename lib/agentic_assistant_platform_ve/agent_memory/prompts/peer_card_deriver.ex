defmodule AgenticAssistantPlatformVe.AgentMemory.Prompts.PeerCardDeriver do
  @moduledoc """
  Builds durable peer-card entry candidates from accepted memory.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard
  alias AgenticAssistantPlatformVe.Chat.Redactor

  @max_content_chars 1_000

  def derive_entries(observations) when is_list(observations) do
    observations
    |> Enum.filter(&match?(%Observation{status: "accepted"}, &1))
    |> Enum.reject(&PeerCard.transient_topic?(&1.content))
    |> Enum.filter(&PeerCard.durable_content?(&1.content))
    |> Enum.map(&entry_from_observation/1)
    |> Enum.reject(&is_nil/1)
  end

  def source_payload(observations) when is_list(observations) do
    %{
      "accepted_observations" =>
        Enum.map(observations, fn %Observation{} = observation ->
          %{
            "observation_id" => observation.id,
            "level" => observation.level,
            "content" => observation.content,
            "confidence" => observation.confidence,
            "source_message_ids" => observation.source_message_ids,
            "source_event_ids" => observation.source_event_ids,
            "source_start_sequence" => observation.source_start_sequence,
            "source_end_sequence" => observation.source_end_sequence
          }
        end),
      "allowed_entry_types" => PeerCard.durable_entry_types(),
      "max_items_per_type" => PeerCard.max_items_per_type()
    }
  end

  def input_hash(observations) do
    observations
    |> source_payload()
    |> Jason.encode!()
    |> then(fn encoded -> :crypto.hash(:sha256, encoded) end)
  end

  defp entry_from_observation(%Observation{} = observation) do
    content =
      observation.content
      |> Redactor.redact()
      |> elem(0)
      |> String.slice(0, @max_content_chars)

    %{
      "entry_type" => PeerCard.entry_type_for(content),
      "content" => content,
      "source_observation_id" => observation.id,
      "source_observation_ids" => [observation.id],
      "source_message_ids" => observation.source_message_ids,
      "source_start_sequence" => observation.source_start_sequence,
      "source_end_sequence" => observation.source_end_sequence,
      "privacy_class" => "derived",
      "retention_policy" => "durable_memory",
      "metadata" => %{
        "source" => "accepted_observation",
        "risk_category" => observation.metadata["risk_category"]
      }
    }
  end
end
