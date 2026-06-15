defmodule Mix.Tasks.Llm.ModelAudit do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Operations.ModelAudit

  @shortdoc "Audits OpenRouter model capabilities for strict live-chat admission"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [model: :string, execute_probe: :boolean],
        aliases: [m: :model]
      )

    model = Keyword.get(opts, :model) || Mix.raise("Pass --model")

    case ModelAudit.audit(model) do
      {:ok, report} ->
        print_report(report)

        if Keyword.get(opts, :execute_probe, false) do
          print_probe(ModelAudit.strict_probe(model))
        else
          Mix.shell().info("pass --execute-probe to spend one live strict-route request")
        end

      {:error, reason} ->
        Mix.raise("model audit failed: #{inspect(reason)}")
    end
  end

  defp print_report(report) do
    Mix.shell().info("model=#{report.model}")
    Mix.shell().info("catalog_status=#{report.catalog_status}")
    Mix.shell().info("route_type=#{report.route_type}")
    Mix.shell().info("required_parameters=#{Enum.join(report.required_parameters, ",")}")

    Mix.shell().info(
      "model_missing_parameters=#{Enum.join(report.model_missing_parameters, ",")}"
    )

    Mix.shell().info("endpoint_count=#{report.endpoint_count}")
    Mix.shell().info("compatible_endpoint_count=#{report.compatible_endpoint_count}")
    Mix.shell().info("live_probe_required=#{report.live_probe_required}")
  end

  defp print_probe(%{} = probe) do
    Mix.shell().info(
      "probe_status=#{probe.status} model=#{probe.model} provider=#{probe.provider} selected_model=#{probe.selected_model} error_type=#{probe.error_type || "-"} failure_class=#{probe.failure_class || "-"} input_tokens=#{probe.input_tokens} output_tokens=#{probe.output_tokens}"
    )
  end
end
