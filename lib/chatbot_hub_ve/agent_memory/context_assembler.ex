defmodule ChatbotHubVe.AgentMemory.ContextAssembler do
  @moduledoc """
  Token-budget context assembly for planner, tool, and final-answer prompts.
  """

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.ContextBudget
  alias ChatbotHubVe.AgentMemory.ContextLayer
  alias ChatbotHubVe.AgentMemory.Observation
  alias ChatbotHubVe.AgentMemory.Peer
  alias ChatbotHubVe.AgentMemory.Session, as: MemorySession
  alias ChatbotHubVe.AgentMemory.SessionSummary, as: MemorySummary
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.PromptXml
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Chat.SessionSummary, as: LegacySummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @version "agent_memory_context_assembler_v1"
  @agent_summary_types ~w(short current_state)
  @max_layer_chars 6_000

  def assemble(%Scope{} = scope, %Session{} = session, chat_messages, opts \\ [])
      when is_list(chat_messages) do
    phase = opts |> Keyword.get(:phase, :planner) |> ContextBudget.normalize_phase()
    prompt_budget = normalize_prompt_budget(Keyword.get(opts, :prompt_budget))

    budget =
      ContextBudget.new(phase, prompt_budget,
        reserved_tokens: Keyword.get(opts, :reserved_tokens, 0),
        max_context_tokens: Keyword.get(opts, :max_context_tokens)
      )

    memory_session = AgentMemory.get_session_by_chat_session(scope, session)

    layers =
      []
      |> Kernel.++(agent_memory_layers(scope, session, memory_session, phase))
      |> Kernel.++(legacy_summary_layers(Keyword.get(opts, :current_summary), memory_session))
      |> Kernel.++(legacy_memory_layers(Keyword.get(opts, :memory), prompt_budget, opts))
      |> Kernel.++(recall_layers(Keyword.get(opts, :recall_context)))
      |> Kernel.++(extra_message_layers(Keyword.get(opts, :extra_messages, [])))
      |> Kernel.++(recent_transcript_layers(chat_messages, phase, opts))

    selection = ContextBudget.select(layers, budget)
    selected_layers = selection.selected_layers
    messages = Enum.map(selected_layers, &ContextLayer.to_message/1)
    transcript_messages = selected_transcript_messages(chat_messages, selected_layers, opts)

    {:ok,
     %{
       messages: messages,
       layers: selected_layers,
       transcript_messages: transcript_messages,
       context_manifest_metadata:
         manifest_metadata(selection, selected_layers, transcript_messages),
       source_token_counts: source_token_counts(selected_layers),
       omissions: omissions(selection.omitted_layers),
       input_token_estimate: selection.used_tokens
     }}
  end

  defp agent_memory_layers(_scope, _session, nil, _phase), do: []

  defp agent_memory_layers(scope, session, %MemorySession{} = memory_session, phase) do
    summaries = agent_summary_layers(scope, memory_session)
    peer_cards = peer_card_layers(scope, session, memory_session)
    conclusions = conclusion_layers(scope, memory_session)
    observations = observation_layers(scope, memory_session, phase)

    summaries ++ peer_cards ++ conclusions ++ observations
  end

  defp agent_summary_layers(scope, memory_session) do
    scope
    |> AgentMemory.list_session_summaries(memory_session, status: "current", limit: 20)
    |> Enum.filter(&(&1.summary_type in @agent_summary_types))
    |> Enum.sort_by(&summary_sort/1)
    |> Enum.map(fn summary ->
      name = if summary.summary_type == "current_state", do: "current_state", else: "summary"

      content =
        """
        #{PromptXml.render("agent_memory_summary", %{"summary_type" => summary.summary_type, "content" => summary.content_redacted, "source_start_sequence" => summary.source_start_sequence, "source_end_sequence" => summary.source_end_sequence})}
        #{PromptXml.rules("agent_memory_summary_policy", ["Usa esta capa solo para continuidad conversacional y resolucion de referencias.", "No muestres identificadores internos ni describas esta memoria al cliente."])}
        """
        |> String.trim()
        |> String.slice(0, @max_layer_chars)

      layer!(
        name: name,
        content: content,
        priority: if(name == "current_state", do: 20, else: 10),
        position: if(name == "current_state", do: 120, else: 110),
        source_metadata: %{
          "source" => "agent_memory_session_summary",
          "summary_id" => summary.id,
          "summary_type" => summary.summary_type,
          "source_start_sequence" => summary.source_start_sequence,
          "source_end_sequence" => summary.source_end_sequence
        }
      )
    end)
  end

  defp peer_card_layers(scope, _session, memory_session) do
    with %Peer{} = shopper <- shopper_peer(scope, memory_session),
         cards when cards != [] <- AgentMemory.list_peer_cards(scope, shopper, limit: 40) do
      payload =
        cards
        |> Enum.map(fn card ->
          %{
            "entry_type" => card.entry_type,
            "content" => card.content,
            "source_observation_ids" => card.source_observation_ids,
            "source_message_ids" => card.source_message_ids
          }
        end)

      [
        layer!(
          name: "peer_card",
          content:
            PromptXml.render("agent_memory_peer_cards", %{"cards" => payload},
              item_tags: %{"cards" => "card"}
            ),
          priority: 30,
          position: 130,
          source_metadata: %{
            "source" => "agent_memory_peer_cards",
            "observed_peer_id" => shopper.id,
            "card_count" => length(cards)
          }
        )
      ]
    else
      _empty -> []
    end
  end

  defp conclusion_layers(scope, memory_session) do
    conclusions =
      AgentMemory.list_conclusions(scope, memory_session, status: "accepted", limit: 80)

    current_state =
      conclusions
      |> Enum.filter(&(&1.conclusion_type == "current_state"))
      |> Enum.take(8)
      |> conclusion_layer("current_state", "agent_memory_current_state", 22, 140)

    contradictions =
      conclusions
      |> Enum.filter(&(&1.conclusion_type == "contradiction"))
      |> Enum.take(8)
      |> conclusion_layer("contradictions", "agent_memory_contradictions", 35, 150)

    relevant =
      conclusions
      |> Enum.reject(&(&1.conclusion_type in ["current_state", "contradiction"]))
      |> Enum.take(8)
      |> conclusion_layer("relevant_conclusions", "agent_memory_relevant_conclusions", 40, 160)

    current_state ++ contradictions ++ relevant
  end

  defp conclusion_layer([], _name, _tag, _priority, _position), do: []

  defp conclusion_layer(conclusions, name, tag, priority, position) do
    payload =
      Enum.map(conclusions, fn conclusion ->
        %{
          "conclusion_type" => conclusion.conclusion_type,
          "content" => conclusion.content,
          "confidence" => conclusion.confidence,
          "source_observation_ids" => conclusion.source_observation_ids,
          "source_message_ids" => conclusion.source_message_ids
        }
      end)

    [
      layer!(
        name: name,
        content: PromptXml.render(tag, %{"items" => payload}, item_tags: %{"items" => "item"}),
        priority: priority,
        position: position,
        source_metadata: %{
          "source" => "agent_memory_conclusions",
          "conclusion_count" => length(conclusions)
        }
      )
    ]
  end

  defp observation_layers(scope, memory_session, phase) do
    observations =
      AgentMemory.list_observations(scope, memory_session, status: "accepted", limit: 100)

    commitments =
      observations
      |> Enum.filter(&(&1.level == "commitment"))
      |> Enum.take(8)
      |> observation_layer(
        "commitments",
        "agent_memory_commitments",
        commitment_priority(phase),
        170
      )

    negative_findings =
      observations
      |> Enum.filter(&(&1.level == "negative_finding"))
      |> Enum.take(8)
      |> observation_layer("negative_findings", "agent_memory_negative_findings", 45, 180)

    commitments ++ negative_findings
  end

  defp observation_layer([], _name, _tag, _priority, _position), do: []

  defp observation_layer(observations, name, tag, priority, position) do
    payload =
      Enum.map(observations, fn %Observation{} = observation ->
        %{
          "level" => observation.level,
          "content" => observation.content,
          "confidence" => observation.confidence,
          "source_event_ids" => observation.source_event_ids,
          "source_message_ids" => observation.source_message_ids
        }
      end)

    [
      layer!(
        name: name,
        content: PromptXml.render(tag, %{"items" => payload}, item_tags: %{"items" => "item"}),
        priority: priority,
        position: position,
        source_metadata: %{
          "source" => "agent_memory_observations",
          "observation_count" => length(observations)
        }
      )
    ]
  end

  defp legacy_summary_layers(%LegacySummary{} = summary, nil) do
    summary
    |> legacy_summary_text()
    |> case do
      "" ->
        []

      text ->
        [
          layer!(
            name: "summary",
            content:
              """
              #{PromptXml.render("resumen_de_conversacion", %{"summary_text" => text})}
              #{PromptXml.rules("politica_de_uso_del_resumen", ["Usa este resumen solo para continuidad conversacional.", "No lo muestres como memoria interna."])}
              """
              |> String.trim(),
            priority: 12,
            position: 110,
            source_metadata: %{
              "source" => "legacy_session_summary",
              "summary_id" => summary.id,
              "source_start_sequence" => summary.source_start_sequence,
              "source_end_sequence" => summary.source_end_sequence
            }
          )
        ]
    end
  end

  defp legacy_summary_layers(_summary, _memory_session), do: []

  defp legacy_memory_layers(%SessionMemory{} = memory, prompt_budget, opts) do
    character_budget =
      prompt_budget
      |> memory_budget_tokens()
      |> PromptBudget.token_to_character_budget()

    memory_opts =
      opts
      |> Keyword.take([:include_prior_topics])
      |> Keyword.put(:character_budget, character_budget)

    case Memory.prompt_text(memory, memory_opts) do
      text when is_binary(text) and text != "" ->
        [
          layer!(
            name: "memory",
            content: text,
            priority: 50,
            position: 190,
            source_metadata: %{"source" => "legacy_session_memory"}
          )
        ]

      _empty ->
        []
    end
  end

  defp legacy_memory_layers(_memory, _prompt_budget, _opts), do: []

  defp recall_layers(recall_context) do
    case ContextRecall.prompt_text(recall_context) do
      text when is_binary(text) and text != "" ->
        [
          layer!(
            name: "older_context_recall",
            content: text,
            priority: 60,
            position: 200,
            source_metadata: %{"source" => "context_recall"}
          )
        ]

      _empty ->
        []
    end
  end

  defp extra_message_layers(messages) when is_list(messages) do
    messages
    |> Enum.with_index(300)
    |> Enum.flat_map(fn
      {%LLMMessage{} = message, position} ->
        name = message.metadata["context_layer"] || "extra_context"

        case ContextLayer.from_message(message,
               priority: priority_for_name(name),
               position: position,
               source_metadata: Map.put(message.metadata, "source", "prompt_builder")
             ) do
          {:ok, layer} -> [layer]
          {:error, _reason} -> []
        end

      _other ->
        []
    end)
  end

  defp extra_message_layers(_messages), do: []

  defp recent_transcript_layers(chat_messages, phase, opts) do
    latest_message = Keyword.get(opts, :latest_message)
    layer_name = transcript_layer_name(phase)
    follow_up? = follow_up_turn?(latest_message)

    chat_messages
    |> Enum.filter(&transcript_message?/1)
    |> reject_same_message(latest_message)
    |> Enum.with_index(800)
    |> Enum.flat_map(fn {%ChatMessage{} = message, position} ->
      priority = transcript_priority(message, follow_up?)

      content =
        PromptXml.render("mensaje_reciente_del_historial", %{
          "role" => message.role,
          "sequence" => message.sequence,
          "content" => message.content_redacted
        })

      [
        layer!(
          name: layer_name,
          role: message.role,
          content: content,
          priority: priority,
          position: position,
          privacy_class: "redacted_message",
          source_metadata: %{
            "source" => "recent_transcript",
            "message_id" => message.id,
            "sequence" => message.sequence,
            "role" => message.role
          }
        )
      ]
    end)
  end

  defp selected_transcript_messages(chat_messages, selected_layers, opts) do
    selected_sequences =
      selected_layers
      |> Enum.filter(&(&1.name in ["recent_transcript", "planner_recent_transcript"]))
      |> Enum.map(& &1.source_metadata["sequence"])
      |> MapSet.new()

    latest_message = Keyword.get(opts, :latest_message)

    chat_messages
    |> Enum.filter(fn
      %ChatMessage{sequence: sequence} -> MapSet.member?(selected_sequences, sequence)
      _message -> false
    end)
    |> maybe_append_latest(latest_message)
  end

  defp manifest_metadata(selection, selected_layers, transcript_messages) do
    transcript_window = transcript_window(transcript_messages)

    %{
      "context_assembler" => %{
        "version" => @version,
        "budget" => selection.budget,
        "layers" => Enum.map(selected_layers, &ContextLayer.manifest_entry/1),
        "source_token_counts" => source_token_counts(selected_layers),
        "input_token_estimate" => selection.used_tokens,
        "omissions" => omissions(selection.omitted_layers)
      },
      "transcript_window" => transcript_window,
      "context_assembler_version" => @version
    }
  end

  defp source_token_counts(layers) do
    Enum.reduce(layers, %{}, fn layer, totals ->
      Map.update(totals, layer.name, layer.token_estimate, &(&1 + layer.token_estimate))
    end)
  end

  defp omissions([]), do: %{"layers" => [], "omitted_count" => 0, "omitted_token_estimate" => 0}

  defp omissions(omitted_layers) do
    %{
      "layers" => omitted_layers,
      "omitted_count" => length(omitted_layers),
      "omitted_token_estimate" => omitted_layers |> Enum.map(& &1["token_estimate"]) |> Enum.sum()
    }
  end

  defp transcript_window(messages) do
    sequences =
      messages
      |> Enum.map(fn
        %ChatMessage{sequence: sequence} when is_integer(sequence) -> sequence
        _message -> nil
      end)
      |> Enum.reject(&is_nil/1)

    %{
      "policy" => @version,
      "selected_message_count" => length(messages),
      "selected_sequence_range" =>
        case sequences do
          [] -> %{}
          values -> %{"start_sequence" => Enum.min(values), "end_sequence" => Enum.max(values)}
        end
    }
  end

  defp shopper_peer(scope, memory_session) do
    Repo.get_by(Peer,
      tenant_id: scope.tenant_id,
      peer_key: Peer.shopper_key(memory_session.session_key)
    )
  end

  defp legacy_summary_text(%LegacySummary{metadata: %{"structured_summary" => structured}})
       when is_map(structured) do
    SessionSummaryContract.prompt_text(structured, 4_000)
  end

  defp legacy_summary_text(%LegacySummary{summary_text_redacted: text}) when is_binary(text),
    do: String.trim(text)

  defp legacy_summary_text(_summary), do: ""

  defp summary_sort(%MemorySummary{summary_type: "short"}), do: {0, 0}
  defp summary_sort(%MemorySummary{summary_type: "current_state"}), do: {1, 0}
  defp summary_sort(%MemorySummary{summary_type: type}), do: {2, type}

  defp transcript_layer_name(:planner), do: "planner_recent_transcript"
  defp transcript_layer_name(_phase), do: "recent_transcript"

  defp transcript_priority(%ChatMessage{role: "assistant"}, true), do: 28
  defp transcript_priority(_message, _follow_up?), do: 90

  defp commitment_priority(:planner), do: 24
  defp commitment_priority(_phase), do: 32

  defp priority_for_name("workflow_state"), do: 15
  defp priority_for_name("grounding_context"), do: 70
  defp priority_for_name("planner_grounding"), do: 70
  defp priority_for_name("evidence_review_context"), do: 70
  defp priority_for_name("terminal_decision_context"), do: 70
  defp priority_for_name(_name), do: 55

  defp transcript_message?(%ChatMessage{role: role, content_redacted: content})
       when role in ["user", "assistant"] and is_binary(content),
       do: String.trim(content) != ""

  defp transcript_message?(_message), do: false

  defp reject_same_message(messages, nil), do: messages

  defp reject_same_message(messages, latest),
    do: Enum.reject(messages, &same_message?(&1, latest))

  defp same_message?(%{id: id}, %{id: id}) when not is_nil(id), do: true

  defp same_message?(%{sequence: sequence}, %{sequence: sequence}) when not is_nil(sequence),
    do: true

  defp same_message?(_left, _right), do: false

  defp maybe_append_latest(messages, nil), do: messages

  defp maybe_append_latest(messages, %ChatMessage{} = latest) do
    if Enum.any?(messages, &same_message?(&1, latest)), do: messages, else: messages ++ [latest]
  end

  defp follow_up_turn?(%ChatMessage{content_redacted: content}) when is_binary(content) do
    normalized =
      content
      |> String.downcase()
      |> String.normalize(:nfd)
      |> String.replace(~r/[\p{Mn}]/u, "")

    Regex.match?(
      ~r/\b(eso|esa|ese|estos|esas|anteriores|opciones|lista|segunda|primera)\b/u,
      normalized
    )
  end

  defp follow_up_turn?(_message), do: false

  defp memory_budget_tokens(%PromptBudget{target_input_tokens: target}) when target <= 8_192,
    do: 400

  defp memory_budget_tokens(_budget), do: 800

  defp normalize_prompt_budget(%PromptBudget{} = budget), do: budget
  defp normalize_prompt_budget(opts) when is_list(opts), do: PromptBudget.new(opts)
  defp normalize_prompt_budget(_budget), do: PromptBudget.new()

  defp layer!(attrs), do: ContextLayer.new!(attrs)
end
