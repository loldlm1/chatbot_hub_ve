defmodule Mix.Tasks.Llm.StrictSchemaReport do
  use Mix.Task

  alias ChatbotHubVe.Operations.StrictSchemaReport

  @shortdoc "Prints a safe strict-schema attempt report for one chat session"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          chat_session_public_id: :string,
          format: :string
        ],
        aliases: [s: :chat_session_public_id, f: :format]
      )

    public_id =
      Keyword.get(opts, :chat_session_public_id) ||
        Mix.raise("Pass --chat-session-public-id chat_sess_...")

    format = Keyword.get(opts, :format, "markdown")

    case StrictSchemaReport.run(chat_session_public_id: public_id) do
      {:ok, report} ->
        print_report(report, format)

      {:error, :not_found} ->
        Mix.raise("chat session not found")

      {:error, :missing_chat_session_public_id} ->
        Mix.raise("Pass --chat-session-public-id chat_sess_...")

      {:error, reason} ->
        Mix.raise("strict schema report failed: #{inspect(reason)}")
    end
  end

  defp print_report(report, "json") do
    report
    |> Jason.encode!(pretty: true)
    |> Mix.shell().info()
  end

  defp print_report(report, "markdown") do
    Mix.shell().info("# Strict Schema Report")
    Mix.shell().info("")
    Mix.shell().info("- tenant_public_id: #{report.tenant_public_id}")
    Mix.shell().info("- chat_session_public_id: #{report.chat_session_public_id}")
    Mix.shell().info("- attempts: #{report.attempt_count}")
    Mix.shell().info("- strict_attempts: #{report.strict_attempt_count}")

    Mix.shell().info(
      "- response_healing_requested: #{report.summary.response_healing_requested_count}"
    )

    Mix.shell().info("- hidden_model_fallbacks: #{report.summary.hidden_model_fallback_count}")
    Mix.shell().info("")
    Mix.shell().info("## Attempts")

    Enum.each(report.attempts, fn attempt ->
      Mix.shell().info(
        [
          "attempt=#{attempt.attempt_id}",
          "n=#{attempt.attempt_number}",
          "status=#{value(attempt.status)}",
          "phase=#{value(attempt.workflow_phase)}",
          "route=#{value(attempt.route_id)}",
          "role=#{value(attempt.route_candidate_role)}",
          "model=#{value(attempt.requested_model)}",
          "selected_provider=#{value(attempt.selected_openrouter_provider)}",
          "strict=#{attempt.strict_schema_strict}",
          "response_format=#{attempt.response_format_sent}",
          "structured_outputs=#{attempt.structured_outputs_sent}",
          "require_params=#{attempt.provider_require_parameters}",
          "healing=#{attempt.response_healing_requested}",
          "finish=#{value(attempt.finish_reason)}",
          "failure=#{value(attempt.failure_category)}",
          "strict_failure=#{value(attempt.strict_schema_failure_category)}",
          "contract=#{value(attempt.contract_failure)}",
          "latency_ms=#{value(attempt.latency_ms)}",
          "input_tokens=#{value(attempt.input_tokens)}",
          "output_tokens=#{value(attempt.output_tokens)}"
        ]
        |> Enum.join(" ")
      )
    end)
  end

  defp print_report(_report, format) do
    Mix.raise("unsupported --format #{inspect(format)}; expected markdown or json")
  end

  defp value(value) when value in [nil, ""], do: "-"
  defp value(value), do: value
end
