defmodule Mix.Tasks.Assistant.StructuredProbe do
  use Mix.Task

  alias ChatbotHubVe.Operations.StructuredOutputProbe

  @shortdoc "Runs a bounded strict structured-output provider probe"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          provider: :string,
          schema: :string,
          model: :string,
          models: :string,
          execute: :boolean,
          matrix: :boolean,
          reasoning: :boolean,
          reasoning_effort: :string,
          max_output_tokens: :integer
        ]
      )

    provider = Keyword.get(opts, :provider) || Mix.raise("Pass --provider cerebras|openrouter")
    schema = Keyword.get(opts, :schema, "planner")
    execute? = Keyword.get(opts, :execute, false)
    matrix? = Keyword.get(opts, :matrix, false)

    base_probe_opts =
      [
        provider: provider,
        schema: schema,
        model: Keyword.get(opts, :model),
        models: parse_models(Keyword.get(opts, :models)),
        reasoning: Keyword.get(opts, :reasoning),
        reasoning_effort: Keyword.get(opts, :reasoning_effort),
        max_output_tokens: Keyword.get(opts, :max_output_tokens)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    reports =
      if matrix? do
        base_probe_opts
        |> matrix_probe_opts()
        |> Enum.map(&run_probe(&1, execute?))
      else
        [run_probe(base_probe_opts, execute?)]
      end

    Enum.each(reports, fn
      {:ok, report} -> print_report(report)
      {:error, reason} -> Mix.raise("structured probe failed: #{inspect(reason)}")
    end)

    unless execute? do
      Mix.shell().info("pass --execute to spend live provider requests")
    end
  end

  defp run_probe(probe_opts, true), do: StructuredOutputProbe.run(probe_opts)
  defp run_probe(probe_opts, false), do: StructuredOutputProbe.dry_run(probe_opts)

  defp matrix_probe_opts(base_opts) do
    provider = Keyword.fetch!(base_opts, :provider)

    schemas =
      case Keyword.get(base_opts, :schema, "planner") do
        schema when schema in ["all", "matrix"] -> ["planner", "final_answer"]
        schema -> [schema]
      end

    reasoning_variants(provider)
    |> Enum.flat_map(fn reasoning_opts ->
      Enum.map(schemas, fn schema ->
        base_opts
        |> Keyword.put(:schema, schema)
        |> Keyword.drop([:reasoning, :reasoning_effort])
        |> Keyword.merge(reasoning_opts)
      end)
    end)
  end

  defp reasoning_variants("openrouter") do
    [
      [reasoning: false],
      [reasoning: %{effort: "low", exclude: false}],
      [reasoning: %{effort: "medium", exclude: false}],
      [reasoning: %{effort: "high", exclude: false}]
    ]
  end

  defp reasoning_variants("cerebras") do
    [
      [reasoning: false],
      [reasoning: true, reasoning_effort: "low"],
      [reasoning: true, reasoning_effort: "medium"],
      [reasoning: true, reasoning_effort: "high"]
    ]
  end

  defp reasoning_variants(_provider), do: [[]]

  defp parse_models(nil), do: nil

  defp parse_models(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> case do
      [] -> nil
      models -> models
    end
  end

  defp parse_models(_value), do: nil

  defp print_report(report) do
    report
    |> report_fields()
    |> Enum.map(fn {label, value} -> "#{label}=#{display_value(value)}" end)
    |> Enum.join(" ")
    |> Mix.shell().info()
  end

  defp report_fields(report) do
    [
      {"status", report.status},
      {"provider", report.provider},
      {"model", report.model},
      {"selected_model", report.selected_model},
      {"schema", report.schema},
      {"schema_name", report.schema_name},
      {"schema_sha", short_sha(report.schema_sha256)},
      {"schema_bytes", value_or(report.schema_bytes, 0)},
      {"strict", report.strict},
      {"response_format", report.response_format_sent},
      {"tools", report.tools_sent},
      {"require_params", report.provider_require_parameters},
      {"reasoning", reasoning_label(report)},
      {"reasoning_shape", reasoning_shape(report)},
      {"refusal", Map.get(report, :message_refusal_present)},
      {"http_status", report.provider_http_status},
      {"error_type", report.error_type},
      {"failure", report.failure_category},
      {"contract", report.contract_failure},
      {"parse", report.response_parse_error},
      {"finish", report.finish_reason},
      {"choices", report.choice_count},
      {"content", content_shape(report)},
      {"input_tokens", value_or(report.input_tokens, 0)},
      {"output_tokens", value_or(report.output_tokens, 0)},
      {"response_sha", short_sha(report.response_sha256)},
      {"response_bytes", value_or(report.response_bytes, 0)},
      {"latency_ms", report.latency_ms}
    ]
  end

  defp display_value(value) when value in [nil, ""], do: "-"
  defp display_value(value), do: value

  defp value_or(value, default) when value in [nil, ""], do: default
  defp value_or(value, _default), do: value

  defp reasoning_label(%{reasoning_enabled: false} = report) do
    ["disabled", Map.get(report, :reasoning_policy)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("/")
  end

  defp reasoning_label(report) do
    [
      report.reasoning_effort,
      report.reasoning_format,
      reasoning_exclude_label(Map.get(report, :reasoning_exclude)),
      Map.get(report, :reasoning_policy)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, "/")
    end
  end

  defp reasoning_shape(report) do
    [
      content_shape(%{
        message_content_type: Map.get(report, :message_reasoning_type),
        message_content_length: Map.get(report, :message_reasoning_length)
      }),
      reasoning_details_label(Map.get(report, :message_reasoning_details_count))
    ]
    |> Enum.reject(&(&1 in [nil, "-", ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, "/")
    end
  end

  defp reasoning_exclude_label(true), do: "exclude"
  defp reasoning_exclude_label("true"), do: "exclude"
  defp reasoning_exclude_label(_value), do: nil

  defp reasoning_details_label(count) when count in [nil, "", "0", 0], do: nil
  defp reasoning_details_label(count), do: "details:#{count}"

  defp short_sha(nil), do: "-"
  defp short_sha(sha) when is_binary(sha), do: String.slice(sha, 0, 12)

  defp content_shape(report) do
    case {report.message_content_type, report.message_content_length} do
      {nil, nil} -> "-"
      {type, nil} -> type
      {nil, length} -> to_string(length)
      {type, length} -> "#{type}:#{length}"
    end
  end
end
