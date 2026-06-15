defmodule Mix.Tasks.Openrouter.CapabilityProbe do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Operations.OpenRouterCapabilityProbe

  @shortdoc "Runs a bounded OpenRouter capability matrix probe"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          execute: :boolean,
          model: :string,
          models: :string,
          scenario: :string,
          provider_strategy: :string,
          max_output_tokens: :integer
        ]
      )

    probe_opts =
      [
        model: Keyword.get(opts, :model),
        models: parse_models(Keyword.get(opts, :models)),
        scenario: Keyword.get(opts, :scenario),
        provider_strategy: Keyword.get(opts, :provider_strategy),
        max_output_tokens: Keyword.get(opts, :max_output_tokens)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    execute? = Keyword.get(opts, :execute, false)

    {:ok, reports} =
      if execute? do
        OpenRouterCapabilityProbe.run(probe_opts)
      else
        OpenRouterCapabilityProbe.dry_run(probe_opts)
      end

    Enum.each(reports, &print_report/1)

    unless execute? do
      Mix.shell().info("pass --execute to spend live OpenRouter requests")
    end
  end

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
      {"scenario", report.scenario},
      {"status", report.status},
      {"model", report.model},
      {"selected_model", report.selected_model},
      {"response_format", report.response_format_sent},
      {"structured_outputs", report.structured_outputs_sent},
      {"tools", report.tools_sent},
      {"tool_choice", report.tool_choice_sent},
      {"tool_choice_value", report.tool_choice_value},
      {"parallel_tool_calls", report.parallel_tool_calls_sent},
      {"require_params", report.provider_require_parameters},
      {"reasoning", report.reasoning_sent},
      {"http_status", report.http_status},
      {"finish", report.finish_reason},
      {"tool_calls", report.tool_call_count},
      {"content_length", report.content_length},
      {"openrouter_provider", report.openrouter_provider},
      {"error_type", report.error_type},
      {"failure", report.failure_category},
      {"body_keys", Enum.join(report.body_keys || [], ",")}
    ]
  end

  defp display_value(value) when value in [nil, ""], do: "-"
  defp display_value(value), do: value
end
