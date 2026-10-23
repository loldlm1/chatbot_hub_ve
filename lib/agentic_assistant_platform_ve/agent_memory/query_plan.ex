defmodule AgenticAssistantPlatformVe.AgentMemory.QueryPlan do
  @moduledoc """
  Deterministic, safe AgentMemory context-selection plan.

  The plan records classifications and hashes only. Raw user text is used only
  while deriving local query-token hashes and is never stored in the struct or
  manifest.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.ContextBudget
  alias AgenticAssistantPlatformVe.Chat.Message, as: ChatMessage
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @version "agent_memory_query_plan_v1"
  @hash_bytes 16

  @follow_up_references [
    eso: "eso",
    esa: "esa",
    ese: "ese",
    estos: "estos",
    estas: "estas",
    esas: "esas",
    esos: "esos",
    anterior: "anterior",
    anteriores: "anteriores",
    antes: "antes",
    lista: "lista",
    opciones: "opciones",
    opcion: "opcion",
    primera: "primera",
    segundo: "segundo",
    segunda: "segunda",
    tercero: "tercero",
    tercera: "tercera",
    mencionado: "mencionado",
    mencionada: "mencionada",
    mencionadas: "mencionadas",
    mencionados: "mencionados",
    cual: "cual",
    cuales: "cuales",
    aquella: "aquella",
    aquello: "aquello",
    volviendo: "volviendo",
    retomando: "retomando",
    descartado: "descartado",
    descartada: "descartada",
    descartados: "descartados",
    descartadas: "descartadas",
    habiamos: "habiamos",
    habiamoslo: "habiamoslo"
  ]

  @price_terms ~w(precio precios costo cuesta barato barata economico economica presupuesto)
  @availability_terms ~w(disponible disponibles stock existencia inventario hay tienen queda quedan)
  @policy_terms ~w(envio garantia devolucion retorno pago pagos entrega politica politicas)
  @product_terms ~w(
    producto productos opcion opciones comprar compra busco busca necesito quiero recomienda
    recomendacion comparar compara mejor compatible sirve
  )

  @stopwords ~w(
    a al algo ante asi aun cada como con cual cuales cuando de del desde donde dos el ella
    en entre era es esa ese eso esos estas este esto estos fue ha hay la las le lo los mas
    me mi mis muy no nos o para pero por que quien se si sin son su sus te tu tus un una
    unas unos y ya
  )

  @phase_products %{
    planner:
      ~w(summary current_state peer_card relevant_conclusions contradictions commitments negative_findings)a,
    final_answer:
      ~w(summary current_state peer_card relevant_conclusions contradictions commitments negative_findings)a,
    tool_orchestrator: ~w(current_state relevant_conclusions negative_findings)a
  }

  @enforce_keys [
    :phase,
    :tenant_hash,
    :session_hash,
    :intent,
    :follow_up_references,
    :recency_window,
    :memory_product_types,
    :contradiction_preference,
    :query_token_hashes,
    :query_hash
  ]
  defstruct [
    :phase,
    :tenant_hash,
    :session_hash,
    :latest_message_hash,
    :latest_sequence,
    :intent,
    :follow_up_references,
    :recency_window,
    :memory_product_types,
    :contradiction_preference,
    :query_token_hashes,
    :query_hash,
    planner_annotations: %{},
    version: @version
  ]

  def build(%Scope{} = scope, %Session{} = session, opts) when is_list(opts) do
    build(scope, session, Keyword.get(opts, :chat_messages, []), opts)
  end

  def build(%Scope{} = scope, %Session{} = session, chat_messages, opts)
      when is_list(chat_messages) and is_list(opts) do
    phase = opts |> Keyword.get(:phase, :planner) |> ContextBudget.normalize_phase()
    latest_message = Keyword.get(opts, :latest_message) || latest_user_message(chat_messages)
    latest_text = message_content(latest_message)
    normalized_text = normalize_text(latest_text)
    follow_up_references = follow_up_references(normalized_text)
    reversal? = reversal_signal?(normalized_text)
    intent = classify_intent(normalized_text, follow_up_references, reversal?, opts)
    latest_sequence = message_sequence(latest_message)

    %__MODULE__{
      phase: phase,
      tenant_hash: hash_ref("tenant", scope.tenant_id),
      session_hash: hash_ref("session", session.id || session.public_id),
      latest_message_hash: latest_message_hash(latest_message),
      latest_sequence: latest_sequence,
      intent: intent,
      follow_up_references: follow_up_references,
      recency_window: recency_window(phase, latest_sequence, follow_up_references),
      memory_product_types: memory_product_types(phase),
      contradiction_preference: contradiction_preference(intent, follow_up_references, reversal?),
      query_token_hashes: query_token_hashes(normalized_text),
      query_hash: query_hash(normalized_text),
      planner_annotations: planner_annotations(opts)
    }
  end

  def manifest(%__MODULE__{} = plan) do
    %{
      "version" => plan.version,
      "phase" => Atom.to_string(plan.phase),
      "tenant_hash" => plan.tenant_hash,
      "session_hash" => plan.session_hash,
      "latest_message_hash" => plan.latest_message_hash,
      "latest_sequence" => plan.latest_sequence,
      "intent" => Atom.to_string(plan.intent),
      "follow_up_references" => Enum.map(plan.follow_up_references, &Atom.to_string/1),
      "recency_window" => stringify_keys(plan.recency_window),
      "memory_product_types" => Enum.map(plan.memory_product_types, &Atom.to_string/1),
      "contradiction_preference" => Atom.to_string(plan.contradiction_preference),
      "query_hash" => plan.query_hash,
      "query_token_hash_count" => length(plan.query_token_hashes),
      "planner_annotations" => stringify_keys(plan.planner_annotations)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  def selection_decision(%__MODULE__{} = plan, product_type, content, opts \\ []) do
    product_type = normalize_product_type(product_type)
    source_end_sequence = Keyword.get(opts, :source_end_sequence)
    score = relevance_score(plan, content)

    cond do
      is_nil(product_type) ->
        {:omit, "unknown_memory_product"}

      product_type not in plan.memory_product_types ->
        {:omit, "phase_excluded"}

      no_query?(plan) ->
        :include

      plan.phase == :tool_orchestrator and score <= 0 ->
        {:omit, "tool_minimal_context"}

      product_type in [:summary, :current_state] ->
        summary_decision(plan, score)

      product_type == :commitments ->
        commitment_decision(plan, score)

      product_type == :peer_card ->
        peer_card_decision(plan, score)

      product_type == :contradictions ->
        contradiction_decision(plan, score)

      product_type in [:relevant_conclusions, :negative_findings] ->
        relevance_or_follow_up_decision(plan, score, source_end_sequence)

      score > 0 ->
        :include

      true ->
        {:omit, "not_query_relevant"}
    end
  end

  def relevance_score(%__MODULE__{query_token_hashes: []}, _content), do: 0.0

  def relevance_score(%__MODULE__{} = plan, content) when is_binary(content) do
    content_hashes = content |> normalize_text() |> query_token_hashes() |> MapSet.new()
    query_hashes = MapSet.new(plan.query_token_hashes)
    shared = MapSet.intersection(query_hashes, content_hashes) |> MapSet.size()

    Float.round(shared / max(MapSet.size(query_hashes), 1), 4)
  end

  def relevance_score(%__MODULE__{}, _content), do: 0.0

  def omission_entry(%__MODULE__{} = plan, attrs) do
    attrs
    |> Map.new()
    |> Map.put_new("query_plan_version", plan.version)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp summary_decision(%__MODULE__{intent: :topic_change}, score) when score <= 0,
    do: {:omit, "stale_current_turn_override"}

  defp summary_decision(%__MODULE__{} = plan, score) do
    cond do
      score > 0 -> :include
      follow_up?(plan) -> :include
      true -> {:omit, "not_query_relevant"}
    end
  end

  defp commitment_decision(%__MODULE__{phase: phase} = plan, score)
       when phase in [:planner, :final_answer] do
    cond do
      plan.intent == :topic_change and score <= 0 -> {:omit, "stale_current_turn_override"}
      score > 0 -> :include
      follow_up?(plan) -> :include
      true -> {:omit, "not_query_relevant"}
    end
  end

  defp commitment_decision(_plan, _score), do: {:omit, "phase_excluded"}

  defp peer_card_decision(%__MODULE__{} = plan, score) do
    cond do
      score > 0 -> :include
      follow_up?(plan) -> :include
      plan.intent in [:product_search, :price_or_availability] -> :include
      true -> {:omit, "not_query_relevant"}
    end
  end

  defp contradiction_decision(%__MODULE__{} = plan, score) do
    cond do
      score > 0 -> :include
      plan.contradiction_preference == :include_for_follow_up -> :include
      true -> {:omit, "not_query_relevant"}
    end
  end

  defp relevance_or_follow_up_decision(plan, score, source_end_sequence) do
    cond do
      score > 0 -> :include
      follow_up?(plan) and source_fresh?(plan, source_end_sequence) -> :include
      true -> {:omit, "not_query_relevant"}
    end
  end

  defp follow_up?(%__MODULE__{follow_up_references: references}), do: references != []

  defp source_fresh?(%__MODULE__{recency_window: %{start_sequence: start_sequence}}, sequence)
       when is_integer(start_sequence) and is_integer(sequence),
       do: sequence >= start_sequence

  defp source_fresh?(_plan, _sequence), do: false

  defp no_query?(%__MODULE__{query_token_hashes: [], latest_message_hash: nil}), do: true
  defp no_query?(_plan), do: false

  defp latest_user_message(chat_messages) do
    chat_messages
    |> Enum.filter(fn
      %ChatMessage{role: "user", content_redacted: content} when is_binary(content) ->
        String.trim(content) != ""

      _message ->
        false
    end)
    |> List.last()
  end

  defp message_content(%ChatMessage{content_redacted: content}) when is_binary(content),
    do: content

  defp message_content(%{content_redacted: content}) when is_binary(content), do: content
  defp message_content(%{"content_redacted" => content}) when is_binary(content), do: content
  defp message_content(_message), do: ""

  defp message_sequence(%ChatMessage{sequence: sequence}) when is_integer(sequence), do: sequence
  defp message_sequence(%{sequence: sequence}) when is_integer(sequence), do: sequence
  defp message_sequence(%{"sequence" => sequence}) when is_integer(sequence), do: sequence
  defp message_sequence(_message), do: nil

  defp latest_message_hash(%ChatMessage{id: id}) when is_integer(id), do: hash_ref("message", id)
  defp latest_message_hash(%{id: id}) when is_integer(id), do: hash_ref("message", id)
  defp latest_message_hash(%{"id" => id}) when is_integer(id), do: hash_ref("message", id)
  defp latest_message_hash(_message), do: nil

  defp classify_intent(_text, _references, true, _opts), do: :topic_change

  defp classify_intent(text, references, _reversal?, opts) do
    annotation_intent = annotation_intent(opts)

    cond do
      annotation_intent in [:product_search, :price_or_availability, :policy_question] ->
        annotation_intent

      contains_any?(text, @price_terms ++ @availability_terms) ->
        :price_or_availability

      contains_any?(text, @policy_terms) ->
        :policy_question

      contains_any?(text, @product_terms) ->
        :product_search

      references != [] ->
        :follow_up

      true ->
        :general
    end
  end

  defp annotation_intent(opts) do
    opts
    |> Keyword.get(:planner_annotations, %{})
    |> Map.new()
    |> Map.get(
      :catalog_intent,
      Map.get(Map.new(Keyword.get(opts, :planner_annotations, %{})), "catalog_intent")
    )
    |> normalize_annotation_intent()
  rescue
    _error -> nil
  end

  defp normalize_annotation_intent(value)
       when value in [:product_search, :product_recommendation],
       do: :product_search

  defp normalize_annotation_intent(value)
       when value in ["product_search", "product_recommendation"],
       do: :product_search

  defp normalize_annotation_intent(value)
       when value in [:price_or_availability, "price_or_availability"],
       do: :price_or_availability

  defp normalize_annotation_intent(value) when value in [:policy_question, "policy_question"],
    do: :policy_question

  defp normalize_annotation_intent(_value), do: nil

  defp contradiction_preference(:topic_change, _references, _reversal?), do: :prefer_current_turn

  defp contradiction_preference(_intent, references, _reversal?) when references != [],
    do: :include_for_follow_up

  defp contradiction_preference(_intent, _references, _reversal?), do: :include_when_relevant

  defp recency_window(_phase, nil, _references), do: %{policy: "unbounded"}

  defp recency_window(phase, latest_sequence, references) do
    window_size =
      case {phase, references != []} do
        {:tool_orchestrator, _follow_up?} -> 4
        {:final_answer, true} -> 12
        {:final_answer, false} -> 6
        {:planner, true} -> 24
        {:planner, false} -> 12
      end

    %{
      policy: "recent_#{window_size}_turns",
      start_sequence: max(latest_sequence - window_size, 1),
      end_sequence: latest_sequence
    }
  end

  defp memory_product_types(phase), do: Map.fetch!(@phase_products, phase)

  defp follow_up_references(""), do: []

  defp follow_up_references(text) do
    @follow_up_references
    |> Enum.filter(fn {_reference, term} ->
      Regex.match?(~r/\b#{Regex.escape(term)}\b/u, text)
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
  end

  defp reversal_signal?(""), do: false

  defp reversal_signal?(text), do: Enum.any?(reversal_patterns(), &Regex.match?(&1, text))

  defp reversal_patterns do
    [
      ~r/\bya no\b/u,
      ~r/\bno quiero\b/u,
      ~r/\bolvida\b/u,
      ~r/\bignora\b/u,
      ~r/\bcambia(?:r)? de tema\b/u,
      ~r/\ben vez de\b/u,
      ~r/\bmejor ahora\b/u,
      ~r/\bahora quiero\b/u,
      ~r/\bahora necesito\b/u
    ]
  end

  defp contains_any?(text, terms) do
    Enum.any?(terms, &Regex.match?(~r/\b#{Regex.escape(&1)}\b/u, text))
  end

  defp query_token_hashes(""), do: []

  defp query_token_hashes(text) do
    text
    |> String.split(~r/[^[:alnum:]]+/u, trim: true)
    |> Enum.reject(&(String.length(&1) < 3))
    |> Enum.reject(&(&1 in @stopwords))
    |> Enum.uniq()
    |> Enum.map(&hash_value/1)
  end

  defp query_hash(""), do: nil
  defp query_hash(text), do: hash_value(text)

  defp normalize_text(value) when is_binary(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
    |> String.trim()
  end

  defp normalize_product_type(type) when is_atom(type), do: type

  defp normalize_product_type(type) when is_binary(type) do
    type
    |> String.trim()
    |> String.downcase()
    |> String.replace("-", "_")
    |> String.to_existing_atom()
  rescue
    ArgumentError -> nil
  end

  defp normalize_product_type(_type), do: nil

  defp planner_annotations(opts) do
    annotations =
      opts
      |> Keyword.get(:planner_annotations, %{})
      |> safe_annotation_map()

    opts
    |> Keyword.take([:planner_stage, :planner_prompt_variant])
    |> Map.new(fn {key, value} -> {key, safe_annotation_value(value)} end)
    |> Map.merge(annotations)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp safe_annotation_map(value) when is_map(value) do
    value
    |> Map.take([
      :catalog_intent,
      "catalog_intent",
      :completion_mode,
      "completion_mode",
      :planner_stage,
      "planner_stage",
      :turn_action,
      "turn_action"
    ])
    |> Map.new(fn {key, value} -> {annotation_key(key), safe_annotation_value(value)} end)
  end

  defp safe_annotation_map(_value), do: %{}

  defp safe_annotation_value(value) when is_atom(value), do: Atom.to_string(value)

  defp safe_annotation_value(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_:-]+/, "_")
    |> String.slice(0, 80)
  end

  defp safe_annotation_value(values) when is_list(values) do
    values
    |> Enum.map(&safe_annotation_value/1)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.take(20)
  end

  defp safe_annotation_value(value) when is_boolean(value), do: value
  defp safe_annotation_value(_value), do: nil

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn {key, value} -> {to_string(key), stringify_value(value)} end)
  end

  defp stringify_value(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify_value(value) when is_map(value), do: stringify_keys(value)
  defp stringify_value(values) when is_list(values), do: Enum.map(values, &stringify_value/1)
  defp stringify_value(value), do: value

  defp annotation_key(key) when key in [:catalog_intent, "catalog_intent"], do: :catalog_intent
  defp annotation_key(key) when key in [:completion_mode, "completion_mode"], do: :completion_mode
  defp annotation_key(key) when key in [:planner_stage, "planner_stage"], do: :planner_stage
  defp annotation_key(key) when key in [:turn_action, "turn_action"], do: :turn_action

  defp hash_ref(_label, nil), do: nil
  defp hash_ref(label, value), do: hash_value("#{label}:#{value}")

  defp hash_value(value) do
    :sha256
    |> :crypto.hash(to_string(value))
    |> binary_part(0, @hash_bytes)
    |> Base.encode16(case: :lower)
  end
end
