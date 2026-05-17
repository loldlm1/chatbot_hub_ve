defmodule ChatbotHubVe.Chat.TenantExpertise do
  alias ChatbotHubVe.Tenants.AssistantProfile

  @default_character_budget 1_800
  @planner_character_budget 1_000

  def compile(profile, opts \\ [])

  def compile(%AssistantProfile{enabled: true} = profile, opts) do
    budget = Keyword.get(opts, :character_budget, @default_character_budget)

    lines =
      [
        bullet("Nicho", profile.niche),
        bullet("Clientes objetivo", profile.target_customers),
        bullet("Intenciones frecuentes", profile.customer_intents),
        bullet("Terminos preferidos", profile.preferred_terms),
        bullet("Criterios de seleccion", profile.selection_heuristics),
        bullet("Preguntas de aclaracion utiles", profile.clarification_questions),
        bullet("Afirmaciones que debes evitar en este nicho", profile.claims_to_avoid),
        bullet("Notas operativas de la tienda", profile.notes)
      ]
      |> Enum.reject(&is_nil/1)

    case lines do
      [] ->
        nil

      _lines ->
        """
        # Contexto Experto Del Tenant
        #{Enum.join(lines, "\n")}

        - Usa este contexto solo para decidir como ayudar dentro de este nicho.
        - No reemplaza ni repite las reglas generales del sistema.
        """
        |> String.trim()
        |> String.slice(0, budget)
    end
  end

  def compile(%AssistantProfile{}, _opts), do: nil
  def compile(_profile, _opts), do: nil

  def compile_for_planner(profile, opts \\ [])

  def compile_for_planner(%AssistantProfile{enabled: true} = profile, opts) do
    budget = Keyword.get(opts, :character_budget, @planner_character_budget)

    lines =
      [
        bullet("Nicho", profile.niche),
        bullet("Intenciones frecuentes", profile.customer_intents),
        bullet("Terminos preferidos", profile.preferred_terms),
        bullet("Criterios de seleccion", profile.selection_heuristics),
        bullet("Senales utiles para aclarar", profile.clarification_questions)
      ]
      |> Enum.reject(&is_nil/1)

    case lines do
      [] ->
        nil

      _lines ->
        """
        # Contexto De Planificacion Del Tenant
        #{Enum.join(lines, "\n")}

        - Usa este contexto solo para interpretar mejor la consulta actual.
        - No inventes productos ni reemplaces el contrato global del planificador.
        """
        |> String.trim()
        |> String.slice(0, budget)
    end
  end

  def compile_for_planner(%AssistantProfile{}, _opts), do: nil
  def compile_for_planner(_profile, _opts), do: nil

  defp bullet(_label, nil), do: nil
  defp bullet(_label, ""), do: nil

  defp bullet(label, values) when is_list(values) do
    values =
      values
      |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
      |> Enum.join("; ")

    if values == "", do: nil, else: "- #{label}: #{values}"
  end

  defp bullet(label, value) when is_binary(value), do: "- #{label}: #{value}"
  defp bullet(_label, _value), do: nil
end
