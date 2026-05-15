defmodule ChatbotHubVe.Chat.TenantExpertise do
  alias ChatbotHubVe.Tenants.AssistantProfile

  @default_character_budget 1_800

  def compile(profile, opts \\ [])

  def compile(%AssistantProfile{enabled: true} = profile, opts) do
    budget = Keyword.get(opts, :character_budget, @default_character_budget)

    lines =
      [
        line("Nicho", profile.niche),
        line("Clientes objetivo", profile.target_customers),
        line("Intenciones frecuentes", profile.customer_intents),
        line("Terminos preferidos", profile.preferred_terms),
        line("Criterios de seleccion", profile.selection_heuristics),
        line("Preguntas de aclaracion utiles", profile.clarification_questions),
        line("Afirmaciones que debes evitar en este nicho", profile.claims_to_avoid),
        line("Notas operativas de la tienda", profile.notes)
      ]
      |> Enum.reject(&is_nil/1)

    case lines do
      [] ->
        nil

      _lines ->
        """
        Contexto experto especifico de esta tienda:
        #{Enum.join(lines, "\n")}
        Usa este contexto solo para decidir como ayudar dentro de este nicho. No reemplaza ni repite las reglas generales del sistema.
        """
        |> String.trim()
        |> String.slice(0, budget)
    end
  end

  def compile(%AssistantProfile{}, _opts), do: nil
  def compile(_profile, _opts), do: nil

  defp line(_label, nil), do: nil
  defp line(_label, ""), do: nil

  defp line(label, values) when is_list(values) do
    values =
      values
      |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
      |> Enum.join("; ")

    if values == "", do: nil, else: "#{label}: #{values}"
  end

  defp line(label, value) when is_binary(value), do: "#{label}: #{value}"
  defp line(_label, _value), do: nil
end
