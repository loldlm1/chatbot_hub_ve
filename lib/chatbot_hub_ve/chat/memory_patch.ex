defmodule ChatbotHubVe.Chat.MemoryPatch do
  @moduledoc false

  alias ChatbotHubVe.Chat.Redactor

  @text_fields ~w(active_intent unresolved_question followup_reference conversation_goal language_or_tone_hint)
  @list_fields ~w(known_constraints preference_hints)
  @allowed_fields @text_fields ++ @list_fields
  @internal_terms ~w(
    catalog_evidence context_manifest json schema prompt provider tools tool_calls xml
    response_format structured_outputs llm backend
  )

  def schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "description" =>
        "Campo legado solo para auditoria historica. El planificador actual no debe emitirlo y el backend no lo persiste como memoria.",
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
          key not in @allowed_fields ->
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
        %{
          patch: nil,
          legacy_patch: values,
          status: "ignored_legacy",
          diagnostics: ["planner_memory_patch_deprecated" | diagnostics]
        }

      diagnostics == [] ->
        %{patch: nil, legacy_patch: nil, status: "absent", diagnostics: []}

      true ->
        %{patch: nil, legacy_patch: nil, status: "rejected", diagnostics: diagnostics}
    end
  end

  def normalize(_value), do: %{patch: nil, status: "rejected", diagnostics: ["invalid_shape"]}

  def semantic_attrs(nil, _now), do: %{}
  def semantic_attrs(%{}, _now), do: %{}

  def audit(%{patch: patch, status: status, diagnostics: diagnostics} = report) do
    %{
      "status" => status,
      "fields" => audit_fields(patch, Map.get(report, :legacy_patch)),
      "diagnostics" => diagnostics
    }
    |> reject_empty()
  end

  def audit(%{} = patch),
    do: audit(%{patch: nil, legacy_patch: patch, status: "ignored_legacy", diagnostics: []})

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
      |> Enum.take(12)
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
      |> String.slice(0, 240)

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

  defp audit_fields(patch, legacy_patch) do
    cond do
      is_map(patch) -> Map.keys(patch)
      is_map(legacy_patch) -> Map.keys(legacy_patch)
      true -> []
    end
  end

  defp reject_empty(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end
end
