defmodule ChatbotHubVe.Chat.TenantExpertise do
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Tenants.AssistantProfile

  @default_character_budget 1_800
  @planner_character_budget 1_000
  @max_warning_count 5

  def compile(profile, opts \\ [])

  def compile(%AssistantProfile{enabled: true} = profile, opts),
    do: profile |> preview(opts) |> Map.get(:content)

  def compile(%AssistantProfile{}, _opts), do: nil
  def compile(_profile, _opts), do: nil

  def compile_for_planner(profile, opts \\ [])

  def compile_for_planner(%AssistantProfile{enabled: true} = profile, opts),
    do: profile |> planner_preview(opts) |> Map.get(:content)

  def compile_for_planner(%AssistantProfile{}, _opts), do: nil
  def compile_for_planner(_profile, _opts), do: nil

  def preview(profile, opts \\ [])

  def preview(%AssistantProfile{enabled: true} = profile, opts) do
    budget = Keyword.get(opts, :character_budget, @default_character_budget)

    build_preview(
      final_answer_lines(profile),
      budget,
      warnings(profile)
    )
  end

  def preview(_profile, opts) do
    budget = Keyword.get(opts, :character_budget, @default_character_budget)
    empty_preview(budget)
  end

  def planner_preview(profile, opts \\ [])

  def planner_preview(%AssistantProfile{enabled: true} = profile, opts) do
    budget = Keyword.get(opts, :character_budget, @planner_character_budget)

    build_preview(
      planner_lines(profile),
      budget,
      warnings(profile)
    )
  end

  def planner_preview(_profile, opts) do
    budget = Keyword.get(opts, :character_budget, @planner_character_budget)
    empty_preview(budget)
  end

  def warnings(%AssistantProfile{enabled: true} = profile) do
    []
    |> maybe_warn(keyword_list?(profile.language_guidance), %{
      code: "keyword_list_language_guidance",
      message:
        "Language guidance looks like a keyword list. Rewrite it as typo, regional wording, or incomplete technical-term handling."
    })
    |> maybe_warn(repeated_terms?(profile), %{
      code: "repeated_profile_terms",
      message:
        "Some expertise entries repeat the same text. Remove duplicates to save prompt budget."
    })
    |> maybe_warn(product_facts_present?(profile), %{
      code: "product_facts_in_expertise",
      message:
        "Product names, SKUs, prices, stock, or exact compatibility facts belong in catalog, RAG, or live facts."
    })
    |> maybe_warn(global_rules_repeated?(profile), %{
      code: "global_rules_repeated",
      message:
        "Global safety, formatting, provider, credential, and read-only rules belong in deterministic system contracts."
    })
    |> Enum.take(@max_warning_count)
    |> Enum.reverse()
  end

  def warnings(_profile), do: []

  defp final_answer_lines(profile) do
    [
      "<nicho_del_asistente>",
      "dominio_de_tienda: #{profile.store_domain}",
      "segmentos_de_clientes: #{clean_list(profile.customer_segments) |> Enum.join("; ")}",
      "trabajos_a_realizar: #{clean_list(profile.jobs_to_be_done) |> Enum.join("; ")}",
      "guia_de_lenguaje: #{clean_list(profile.language_guidance) |> Enum.join("; ")}",
      "dimensiones_de_seleccion: #{clean_list(profile.selection_dimensions) |> Enum.join("; ")}",
      "politica_de_desambiguacion: #{clean_list(profile.disambiguation_policy) |> Enum.join("; ")}",
      "limites_del_nicho: #{clean_list(profile.niche_boundaries) |> Enum.join("; ")}",
      "</nicho_del_asistente>",
      "<politica_del_nicho>",
      "Usa este contexto solo para decidir como ayudar dentro de este nicho.",
      "No reemplaza las reglas generales, el catalogo, la memoria ni los hechos en vivo.",
      "</politica_del_nicho>"
    ]
  end

  defp planner_lines(profile) do
    [
      "<nicho_del_asistente>",
      "dominio_de_tienda: #{profile.store_domain}",
      "trabajos_a_realizar: #{clean_list(profile.jobs_to_be_done) |> Enum.join("; ")}",
      "guia_de_lenguaje: #{clean_list(profile.language_guidance) |> Enum.join("; ")}",
      "dimensiones_de_seleccion: #{clean_list(profile.selection_dimensions) |> Enum.join("; ")}",
      "politica_de_desambiguacion: #{clean_list(profile.disambiguation_policy) |> Enum.join("; ")}",
      "limites_del_nicho: #{clean_list(profile.niche_boundaries) |> Enum.join("; ")}",
      "</nicho_del_asistente>",
      "<politica_del_nicho>",
      "Usa este contexto solo para interpretar mejor la consulta actual.",
      "</politica_del_nicho>"
    ]
  end

  defp build_preview(lines, budget, warnings) do
    {content, truncated?} = trim_lines(lines, budget)

    %{
      content: empty_to_nil(content),
      character_count: String.length(content),
      token_estimate: PromptBudget.estimate_tokens(content),
      character_budget: budget,
      truncated?: truncated?,
      warnings: warnings
    }
  end

  defp empty_preview(budget, warnings \\ []) do
    %{
      content: nil,
      character_count: 0,
      token_estimate: 0,
      character_budget: budget,
      truncated?: false,
      warnings: warnings
    }
  end

  defp trim_lines(lines, budget) when is_integer(budget) and budget > 0 do
    {kept, _characters, skipped?} =
      Enum.reduce(lines, {[], 0, false}, fn line, {kept, characters, skipped?} ->
        separator = if kept == [], do: 0, else: 1
        line_length = String.length(line) + separator

        if characters + line_length <= budget do
          {[line | kept], characters + line_length, skipped?}
        else
          {kept, characters, true}
        end
      end)

    content =
      kept
      |> Enum.reverse()
      |> Enum.join("\n")
      |> String.trim()

    {content, skipped?}
  end

  defp trim_lines(_lines, _budget), do: {"", true}

  defp clean_list(values) when is_list(values) do
    values
    |> Enum.filter(&(is_binary(&1) and String.trim(&1) != ""))
    |> Enum.map(&String.trim/1)
  end

  defp clean_list(_values), do: []

  defp json_payload(payload) do
    payload
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
  end

  defp keyword_list?(values) when is_list(values) do
    short_single_word_count =
      Enum.count(values, fn value ->
        value = normalize_warning_text(value)

        value != "" and String.length(value) <= 24 and
          length(String.split(value, ~r/\s+/, trim: true)) == 1
      end)

    short_single_word_count >= 4
  end

  defp keyword_list?(_values), do: false

  defp repeated_terms?(%AssistantProfile{} = profile) do
    values =
      profile
      |> profile_values()
      |> Enum.map(&normalize_warning_text/1)
      |> Enum.reject(&(&1 == ""))

    length(values) != length(Enum.uniq(values))
  end

  defp product_facts_present?(%AssistantProfile{} = profile) do
    profile
    |> profile_values()
    |> Enum.map(&normalize_warning_text/1)
    |> Enum.any?(
      &Regex.match?(~r/\b(sku|codigo|precio|stock|existencia|en stock|bs\.?|usd|\$)\b/i, &1)
    )
  end

  defp global_rules_repeated?(%AssistantProfile{} = profile) do
    profile
    |> profile_values(except: [:niche_boundaries])
    |> Enum.map(&normalize_warning_text/1)
    |> Enum.any?(
      &Regex.match?(
        ~r/(no\s+(invent|infer)|texto plano|read[- ]?only|solo productos recuperados|no uses html|token|credencial|provider|proveedor)/i,
        &1
      )
    )
  end

  defp profile_values(%AssistantProfile{} = profile, opts \\ []) do
    except = Keyword.get(opts, :except, [])

    fields =
      [
        :store_domain,
        :customer_segments,
        :jobs_to_be_done,
        :language_guidance,
        :selection_dimensions,
        :disambiguation_policy,
        :niche_boundaries
      ] -- except

    Enum.flat_map(fields, fn field ->
      profile
      |> Map.get(field)
      |> List.wrap()
    end)
  end

  defp maybe_warn(warnings, true, warning), do: [warning | warnings]
  defp maybe_warn(warnings, _condition, _warning), do: warnings

  defp normalize_warning_text(value) when is_binary(value) do
    value
    |> String.downcase()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp normalize_warning_text(_value), do: ""

  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value
end
