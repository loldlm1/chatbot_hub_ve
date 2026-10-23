defmodule AgenticAssistantPlatformVe.Assistants.Expertise do
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  @default_character_budget 1_800
  @planner_character_budget 1_000
  @max_warning_count 5

  def compile(profile, opts \\ [])

  def compile(%ExpertiseProfile{enabled: true} = profile, opts),
    do: profile |> preview(opts) |> Map.get(:content)

  def compile(%ExpertiseProfile{}, _opts), do: nil
  def compile(_profile, _opts), do: nil

  def compile_for_planner(profile, opts \\ [])

  def compile_for_planner(%ExpertiseProfile{enabled: true} = profile, opts),
    do: profile |> planner_preview(opts) |> Map.get(:content)

  def compile_for_planner(%ExpertiseProfile{}, _opts), do: nil
  def compile_for_planner(_profile, _opts), do: nil

  def preview(profile, opts \\ [])

  def preview(%ExpertiseProfile{enabled: true} = profile, opts) do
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

  def planner_preview(%ExpertiseProfile{enabled: true} = profile, opts) do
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

  def warnings(%ExpertiseProfile{enabled: true} = profile) do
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
      PromptXml.render("nicho_del_asistente", profile_context(profile),
        item_tags: profile_item_tags()
      ),
      PromptXml.rules("politica_del_nicho", [
        "Usa este nicho solo para adaptar ayuda, vocabulario y criterios de seleccion.",
        "No reemplaza reglas globales ni hechos de catalogo, memoria o datos en vivo."
      ])
    ]
    |> Enum.join("\n")
    |> String.split("\n", trim: true)
  end

  defp planner_lines(profile) do
    profile =
      profile
      |> profile_context()
      |> Map.drop(["customer_segments"])

    [
      PromptXml.render("nicho_del_asistente", profile, item_tags: profile_item_tags()),
      PromptXml.rules("politica_del_nicho", [
        "Usa este nicho solo para interpretar intencion, terminos y desambiguacion."
      ])
    ]
    |> Enum.join("\n")
    |> String.split("\n", trim: true)
  end

  defp profile_context(%ExpertiseProfile{} = profile) do
    %{
      "store_domain" => profile.store_domain,
      "customer_segments" => clean_list(profile.customer_segments),
      "jobs_to_be_done" => clean_list(profile.jobs_to_be_done),
      "language_guidance" => clean_list(profile.language_guidance),
      "selection_dimensions" => clean_list(profile.selection_dimensions),
      "disambiguation_policy" => clean_list(profile.disambiguation_policy),
      "niche_boundaries" => clean_list(profile.niche_boundaries)
    }
  end

  defp profile_item_tags do
    %{
      "customer_segments" => "segment",
      "disambiguation_policy" => "rule",
      "jobs_to_be_done" => "job",
      "language_guidance" => "guidance",
      "niche_boundaries" => "boundary",
      "selection_dimensions" => "dimension"
    }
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

  defp repeated_terms?(%ExpertiseProfile{} = profile) do
    values =
      profile
      |> profile_values()
      |> Enum.map(&normalize_warning_text/1)
      |> Enum.reject(&(&1 == ""))

    length(values) != length(Enum.uniq(values))
  end

  defp product_facts_present?(%ExpertiseProfile{} = profile) do
    profile
    |> profile_values()
    |> Enum.map(&normalize_warning_text/1)
    |> Enum.any?(
      &Regex.match?(~r/\b(sku|codigo|precio|stock|existencia|en stock|bs\.?|usd|\$)\b/i, &1)
    )
  end

  defp global_rules_repeated?(%ExpertiseProfile{} = profile) do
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

  defp profile_values(%ExpertiseProfile{} = profile, opts \\ []) do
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
