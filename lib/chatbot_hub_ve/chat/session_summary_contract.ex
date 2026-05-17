defmodule ChatbotHubVe.Chat.SessionSummaryContract do
  @moduledoc false

  alias ChatbotHubVe.Chat.CompactionPolicy

  @version "structured_compaction_v1"
  @required_fields ~w(
    summary_text
    stable_customer_intent
    known_constraints
    products_discussed
    negative_catalog_findings
    unresolved_questions
    safe_alternatives
    decisions_already_made
    stale_or_dropped_context
    handoff_notes_for_next_turn
  )
  @list_fields @required_fields -- ~w(summary_text stable_customer_intent)
  @summary_max_characters 2_400
  @string_max_characters 360
  @max_list_items 8

  def version, do: @version
  def required_fields, do: @required_fields

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "chat_session_compaction",
        "strict" => true,
        "schema" => json_schema()
      }
    }
  end

  def json_schema do
    %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => @required_fields,
      "properties" =>
        %{
          "summary_text" => %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => @summary_max_characters,
            "description" => "Resumen operativo redactado de la conversacion compactada."
          },
          "stable_customer_intent" => %{
            "type" => "string",
            "maxLength" => @string_max_characters,
            "description" => "Intencion estable del visitante si sigue siendo util."
          }
        }
        |> Map.merge(Map.new(@list_fields, fn field -> {field, list_schema(field)} end))
    }
  end

  def parse(content, opts \\ [])

  def parse(content, opts) when is_binary(content) do
    with {:ok, decoded} <- decode_json(content),
         {:ok, structured} <- normalize(decoded, opts) do
      {:ok, structured}
    end
  end

  def parse(_content, _opts), do: {:error, :invalid_summary}

  def summary_text(%{} = structured, opts \\ []) do
    policy = Keyword.get(opts, :policy)
    summary = structured["summary_text"] || structured[:summary_text] || ""

    max_characters =
      case policy do
        %CompactionPolicy{} -> CompactionPolicy.summary_character_max(policy)
        _other -> @summary_max_characters
      end

    summary
    |> to_string()
    |> String.trim()
    |> String.slice(0, max_characters)
  end

  def prompt_text(%{} = structured, character_budget) when is_integer(character_budget) do
    structured
    |> to_summary_sections()
    |> String.trim()
    |> String.slice(0, max(character_budget, 0))
  end

  def prompt_text(_structured, _character_budget), do: ""

  def metadata(%{} = structured) do
    %{
      "summary_contract_version" => @version,
      "structured_summary" => structured,
      "summary_quality" => quality_flags(structured)
    }
  end

  defp normalize(%{} = decoded, opts) do
    decoded = Map.new(decoded, fn {key, value} -> {to_string(key), value} end)

    missing = Enum.reject(@required_fields, &Map.has_key?(decoded, &1))
    unknown = Map.keys(decoded) -- @required_fields

    cond do
      missing != [] ->
        {:error, {:missing_fields, missing}}

      unknown != [] ->
        {:error, {:unknown_fields, unknown}}

      true ->
        summary = normalize_string(decoded["summary_text"], @summary_max_characters)
        intent = normalize_string(decoded["stable_customer_intent"], @string_max_characters)

        if summary == "" do
          {:error, :empty_summary}
        else
          structured =
            @list_fields
            |> Map.new(fn field ->
              {field, normalize_list(decoded[field], @max_list_items, @string_max_characters)}
            end)
            |> Map.put("summary_text", bounded_summary(summary, opts))
            |> Map.put("stable_customer_intent", intent)

          {:ok, structured}
        end
    end
  end

  defp normalize(_decoded, _opts), do: {:error, :invalid_summary}

  defp bounded_summary(summary, opts) do
    policy = Keyword.get(opts, :policy)

    max_characters =
      case policy do
        %CompactionPolicy{} -> CompactionPolicy.summary_character_max(policy)
        _other -> @summary_max_characters
      end

    String.slice(summary, 0, max_characters)
  end

  defp decode_json(content) do
    content = String.trim(content)

    with {:error, _error} <- Jason.decode(content),
         {:ok, extracted} <- extract_json_object(content) do
      Jason.decode(extracted)
    end
    |> case do
      {:ok, decoded} -> {:ok, decoded}
      {:error, _error} -> {:error, :invalid_json}
    end
  end

  defp extract_json_object(content) do
    content =
      content
      |> String.replace(~r/^```(?:json)?\s*/i, "")
      |> String.replace(~r/\s*```$/, "")
      |> String.trim()

    case Regex.run(~r/\{.*\}/s, content) do
      [json] -> {:ok, json}
      _other -> {:error, :invalid_json}
    end
  end

  defp normalize_list(values, max_items, max_characters) when is_list(values) do
    values
    |> Enum.map(&normalize_list_item(&1, max_characters))
    |> Enum.reject(&(&1 == ""))
    |> Enum.take(max_items)
  end

  defp normalize_list(_values, _max_items, _max_characters), do: []

  defp normalize_list_item(value, max_characters) when is_binary(value) do
    normalize_string(value, max_characters)
  end

  defp normalize_list_item(%{} = value, max_characters) do
    value
    |> Enum.map(fn {key, val} -> "#{key}: #{val}" end)
    |> Enum.join(", ")
    |> normalize_string(max_characters)
  end

  defp normalize_list_item(value, max_characters) do
    value
    |> to_string()
    |> normalize_string(max_characters)
  rescue
    _error -> ""
  end

  defp normalize_string(value, max_characters) when is_binary(value) do
    value
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.slice(0, max_characters)
  end

  defp normalize_string(nil, _max_characters), do: ""

  defp normalize_string(value, max_characters) do
    value
    |> to_string()
    |> normalize_string(max_characters)
  rescue
    _error -> ""
  end

  defp list_schema(field) do
    %{
      "type" => "array",
      "maxItems" => @max_list_items,
      "description" => field_description(field),
      "items" => %{
        "type" => "string",
        "maxLength" => @string_max_characters
      }
    }
  end

  defp field_description("known_constraints"),
    do: "Restricciones, preferencias o contexto estable."

  defp field_description("products_discussed"), do: "Productos o categorias ya mencionadas."

  defp field_description("negative_catalog_findings"),
    do: "Busquedas o necesidades que no tuvieron evidencia suficiente."

  defp field_description("unresolved_questions"), do: "Preguntas abiertas importantes."
  defp field_description("safe_alternatives"), do: "Alternativas seguras y no inventadas."

  defp field_description("decisions_already_made"),
    do: "Aclaraciones o decisiones que no deben repetirse."

  defp field_description("stale_or_dropped_context"),
    do: "Contexto viejo, irrelevante o descartado para no reintroducirlo."

  defp field_description("handoff_notes_for_next_turn"),
    do: "Notas internas redactadas para mantener continuidad."

  defp to_summary_sections(structured) do
    [
      {"Resumen", structured["summary_text"]},
      {"Intencion estable", structured["stable_customer_intent"]},
      {"Restricciones conocidas", structured["known_constraints"]},
      {"Productos discutidos", structured["products_discussed"]},
      {"Hallazgos negativos", structured["negative_catalog_findings"]},
      {"Preguntas abiertas", structured["unresolved_questions"]},
      {"Alternativas seguras", structured["safe_alternatives"]},
      {"Decisiones ya tomadas", structured["decisions_already_made"]},
      {"Contexto descartado", structured["stale_or_dropped_context"]},
      {"Notas para el siguiente turno", structured["handoff_notes_for_next_turn"]}
    ]
    |> Enum.map_join("\n", &section_text/1)
  end

  defp section_text({_label, nil}), do: ""
  defp section_text({_label, ""}), do: ""
  defp section_text({_label, []}), do: ""
  defp section_text({label, value}) when is_binary(value), do: "#{label}: #{value}"

  defp section_text({label, values}) when is_list(values) do
    lines = Enum.map_join(values, "\n", &"- #{&1}")
    "#{label}:\n#{lines}"
  end

  defp quality_flags(structured) do
    %{
      "has_intent" => structured["stable_customer_intent"] not in [nil, ""],
      "constraint_count" => length(structured["known_constraints"] || []),
      "product_count" => length(structured["products_discussed"] || []),
      "negative_finding_count" => length(structured["negative_catalog_findings"] || []),
      "unresolved_question_count" => length(structured["unresolved_questions"] || [])
    }
  end
end
