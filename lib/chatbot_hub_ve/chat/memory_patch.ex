defmodule ChatbotHubVe.Chat.MemoryPatch do
  @moduledoc false

  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.SessionMemory

  @text_fields ~w(active_intent unresolved_question followup_reference conversation_goal language_or_tone_hint)
  @list_fields ~w(known_constraints preference_hints)
  @allowed_fields MapSet.new(@text_fields ++ @list_fields)
  @internal_terms ~w(
    catalog_evidence context_manifest json schema prompt provider tools tool_calls xml
    response_format structured_outputs llm backend
  )

  def schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "description" =>
        "Memoria semantica opcional propuesta por el planificador; no debe contener productos, precios, stock ni hechos de catalogo.",
      "properties" => %{
        "active_intent" =>
          text_schema("Intencion activa semanticamente resumida para continuidad conversacional."),
        "known_constraints" =>
          list_schema("Restricciones semanticas del cliente expresadas como frases cortas."),
        "unresolved_question" =>
          text_schema("Pregunta o dato critico pendiente que ayudaria a continuar."),
        "preference_hints" =>
          list_schema("Preferencias suaves inferidas del cliente, sin hechos de catalogo."),
        "followup_reference" =>
          text_schema("Referencia breve que conecta este turno con opciones o temas recientes."),
        "conversation_goal" =>
          text_schema("Objetivo conversacional actual expresado de forma general."),
        "language_or_tone_hint" =>
          text_schema("Pista breve de lenguaje o tono util para responder naturalmente.")
      }
    }
  end

  def normalize(nil), do: %{patch: nil, status: "absent", diagnostics: []}

  def normalize(value) when value in ["", []],
    do: %{patch: nil, status: "absent", diagnostics: []}

  def normalize(%{} = patch) do
    {values, diagnostics} =
      Enum.reduce(patch, {%{}, []}, fn {key, value}, {acc, diagnostics} ->
        key = to_string(key)

        cond do
          not MapSet.member?(@allowed_fields, key) ->
            {acc, diagnostics ++ ["ignored_unknown_field:#{key}"]}

          key in @text_fields ->
            put_text_field(acc, diagnostics, key, value)

          key in @list_fields ->
            put_list_field(acc, diagnostics, key, value)
        end
      end)

    values = reject_empty(values)

    cond do
      map_size(values) > 0 ->
        %{patch: values, status: "accepted", diagnostics: diagnostics}

      diagnostics == [] ->
        %{patch: nil, status: "absent", diagnostics: []}

      true ->
        %{patch: nil, status: "rejected", diagnostics: diagnostics}
    end
  end

  def normalize(_value), do: %{patch: nil, status: "rejected", diagnostics: ["invalid_shape"]}

  def semantic_attrs(nil, _now), do: %{}

  def semantic_attrs(%{} = patch, now) do
    active_intent = Map.get(patch, "active_intent")
    unresolved_question = Map.get(patch, "unresolved_question")

    %{
      active_intent: active_intent,
      normalized_intent: active_intent,
      known_constraints: constraint_items(Map.get(patch, "known_constraints", []), now),
      unresolved_question: unresolved_question,
      unresolved_questions: unresolved_question_items(unresolved_question, active_intent, now),
      metadata: semantic_metadata(patch)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  def audit(%{patch: patch, status: status, diagnostics: diagnostics}) do
    %{
      "status" => status,
      "fields" => if(is_map(patch), do: Map.keys(patch), else: []),
      "diagnostics" => diagnostics
    }
    |> reject_empty()
  end

  def audit(%{} = patch), do: audit(%{patch: patch, status: "accepted", diagnostics: []})
  def audit(nil), do: %{"status" => "absent"}

  defp text_schema(description) do
    %{
      "type" => "string",
      "description" => description
    }
  end

  defp list_schema(description) do
    %{
      "type" => "array",
      "description" => description,
      "items" => %{
        "type" => "string",
        "description" => "Frase corta de memoria semantica validada por el backend."
      }
    }
  end

  defp put_text_field(acc, diagnostics, key, value) do
    case safe_text_value(value) do
      {:ok, text} -> {Map.put(acc, key, text), diagnostics}
      {:skip, reason} -> {acc, diagnostics ++ ["ignored_#{key}:#{reason}"]}
    end
  end

  defp put_list_field(acc, diagnostics, key, values) when is_list(values) do
    {items, item_diagnostics} =
      values
      |> Enum.take(SessionMemory.max_items())
      |> Enum.reduce({[], []}, fn value, {items, item_diagnostics} ->
        case safe_text_value(value) do
          {:ok, text} -> {items ++ [text], item_diagnostics}
          {:skip, reason} -> {items, item_diagnostics ++ ["ignored_#{key}:#{reason}"]}
        end
      end)

    if items == [] do
      {acc, diagnostics ++ item_diagnostics}
    else
      {Map.put(acc, key, items), diagnostics ++ item_diagnostics}
    end
  end

  defp put_list_field(acc, diagnostics, key, _value),
    do: {acc, diagnostics ++ ["ignored_#{key}:invalid_list"]}

  defp safe_text_value(value) when is_binary(value) do
    value =
      value
      |> Redactor.redact()
      |> elem(0)
      |> String.trim()
      |> String.replace("\n", " ")
      |> String.replace("\r", " ")
      |> String.slice(0, SessionMemory.max_short_text())

    cond do
      value == "" -> {:skip, "blank"}
      internal_term?(value) -> {:skip, "internal_term"}
      true -> {:ok, value}
    end
  end

  defp safe_text_value(_value), do: {:skip, "invalid_text"}

  defp internal_term?(value) do
    value = String.downcase(value)
    Enum.any?(@internal_terms, &String.contains?(value, &1))
  end

  defp constraint_items(values, now) when is_list(values) do
    values
    |> Enum.map(fn value ->
      %{
        "value" => value,
        "source" => "planner_memory_patch",
        "at" => DateTime.to_iso8601(now)
      }
    end)
  end

  defp unresolved_question_items(nil, _active_intent, _now), do: []
  defp unresolved_question_items("", _active_intent, _now), do: []

  defp unresolved_question_items(question, active_intent, now) do
    [
      %{
        "question" => question,
        "intent" => active_intent || question,
        "source" => "planner_memory_patch",
        "at" => DateTime.to_iso8601(now)
      }
    ]
  end

  defp semantic_metadata(%{} = patch) do
    patch
    |> Map.take([
      "preference_hints",
      "followup_reference",
      "conversation_goal",
      "language_or_tone_hint"
    ])
    |> Map.put("source", "planner_memory_patch")
    |> reject_empty()
  end

  defp reject_empty(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end
end
