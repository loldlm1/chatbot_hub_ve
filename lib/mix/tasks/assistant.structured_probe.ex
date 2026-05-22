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
          execute: :boolean,
          reasoning: :boolean,
          reasoning_effort: :string,
          max_output_tokens: :integer
        ]
      )

    provider = Keyword.get(opts, :provider) || Mix.raise("Pass --provider cerebras|openrouter")
    schema = Keyword.get(opts, :schema, "planner")
    execute? = Keyword.get(opts, :execute, false)

    probe_opts =
      [
        provider: provider,
        schema: schema,
        model: Keyword.get(opts, :model),
        reasoning: Keyword.get(opts, :reasoning),
        reasoning_effort: Keyword.get(opts, :reasoning_effort),
        max_output_tokens: Keyword.get(opts, :max_output_tokens)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    result =
      if execute? do
        StructuredOutputProbe.run(probe_opts)
      else
        StructuredOutputProbe.dry_run(probe_opts)
      end

    case result do
      {:ok, report} ->
        print_report(report)

        unless execute? do
          Mix.shell().info("pass --execute to spend one live provider request")
        end

      {:error, reason} ->
        Mix.raise("structured probe failed: #{inspect(reason)}")
    end
  end

  defp print_report(report) do
    [
      "status=#{report.status}",
      "provider=#{report.provider}",
      "model=#{report.model || "-"}",
      "selected_model=#{report.selected_model || "-"}",
      "schema=#{report.schema}",
      "schema_name=#{report.schema_name || "-"}",
      "schema_sha=#{short_sha(report.schema_sha256)}",
      "schema_bytes=#{report.schema_bytes || 0}",
      "strict=#{report.strict}",
      "response_format=#{report.response_format_sent}",
      "tools=#{report.tools_sent}",
      "require_params=#{report.provider_require_parameters}",
      "reasoning=#{reasoning_label(report)}",
      "http_status=#{report.provider_http_status || "-"}",
      "error_type=#{report.error_type || "-"}",
      "failure=#{report.failure_category || "-"}",
      "contract=#{report.contract_failure || "-"}",
      "parse=#{report.response_parse_error || "-"}",
      "finish=#{report.finish_reason || "-"}",
      "choices=#{report.choice_count || "-"}",
      "content=#{content_shape(report)}",
      "input_tokens=#{report.input_tokens || 0}",
      "output_tokens=#{report.output_tokens || 0}",
      "response_sha=#{short_sha(report.response_sha256)}",
      "response_bytes=#{report.response_bytes || 0}",
      "latency_ms=#{report.latency_ms || "-"}"
    ]
    |> Enum.join(" ")
    |> Mix.shell().info()
  end

  defp reasoning_label(%{reasoning_enabled: false}), do: "disabled"

  defp reasoning_label(report) do
    [report.reasoning_effort, report.reasoning_format]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "-"
      values -> Enum.join(values, "/")
    end
  end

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
