defmodule Mix.Tasks.Openrouter.StrictSchemaProbe do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Operations.OpenRouterStrictSchemaProbe

  @shortdoc "Runs a bounded OpenRouter strict-schema route probe"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          routes: :string,
          phase: :string,
          samples: :integer,
          healing: :string,
          execute: :boolean,
          daily_attempt_limit: :integer,
          max_live_attempts: :integer,
          max_output_tokens: :integer,
          provider_strategy: :string,
          format: :string
        ],
        aliases: [t: :tenant_public_id, r: :routes, p: :phase, s: :samples, h: :healing]
      )

    probe_opts =
      [
        tenant_public_id: Keyword.get(opts, :tenant_public_id),
        routes: Keyword.get(opts, :routes),
        phase: Keyword.get(opts, :phase),
        samples: Keyword.get(opts, :samples),
        healing: Keyword.get(opts, :healing),
        daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit),
        max_live_attempts: Keyword.get(opts, :max_live_attempts),
        max_output_tokens: Keyword.get(opts, :max_output_tokens),
        provider_strategy: Keyword.get(opts, :provider_strategy)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    result =
      if Keyword.get(opts, :execute, false) do
        OpenRouterStrictSchemaProbe.run(probe_opts)
      else
        OpenRouterStrictSchemaProbe.dry_run(probe_opts)
      end

    case result do
      {:ok, report} ->
        print_report(report, Keyword.get(opts, :format, "text"))

        unless Keyword.get(opts, :execute, false) do
          Mix.shell().info("pass --execute to spend live OpenRouter requests")
        end

      {:error, reason} ->
        raise_for(reason)
    end
  end

  defp print_report(report, "json") do
    report
    |> Jason.encode!(pretty: true)
    |> Mix.shell().info()
  end

  defp print_report(report, "text") do
    Mix.shell().info("# OpenRouter Strict Schema Probe")
    Mix.shell().info("tenant_public_id=#{report.tenant_public_id}")
    Mix.shell().info("status=#{report.status}")
    Mix.shell().info("workflow_contract=#{report.workflow_contract}")
    Mix.shell().info("routes=#{Enum.join(report.routes, ",")}")
    Mix.shell().info("phases=#{Enum.join(report.phases, ",")}")
    Mix.shell().info("healing=#{Enum.join(report.healing_modes, ",")}")
    Mix.shell().info("samples=#{report.samples}")
    Mix.shell().info("planned_attempts=#{report.planned_attempts}")
    Mix.shell().info("executed_attempts=#{report.executed_attempts}")
    Mix.shell().info("daily_attempt_limit=#{report.daily_attempt_limit}")
    Mix.shell().info("max_live_attempts=#{report.max_live_attempts}")
    Mix.shell().info("summary=#{Jason.encode!(report.summary)}")

    Enum.each(report.probes, fn probe ->
      Mix.shell().info(
        [
          "probe route=#{probe.route_id}",
          "phase=#{probe.phase}",
          "sample=#{probe.sample_index}",
          "healing=#{probe.healing_mode}",
          "status=#{probe.status}",
          "model=#{probe.requested_model}",
          "selected_model=#{value(probe.selected_model)}",
          "provider=#{value(probe.selected_openrouter_provider)}",
          "strict=#{probe.strict}",
          "response_format=#{probe.response_format_sent}",
          "structured_outputs=#{probe.structured_outputs_sent}",
          "require_params=#{probe.provider_require_parameters}",
          "plugin_ids=#{Enum.join(probe.plugin_ids || [], ",")}",
          "healing_requested=#{probe.response_healing_requested}",
          "finish=#{value(probe.finish_reason)}",
          "failure=#{value(probe.failure_category)}",
          "strict_failure=#{value(probe.strict_schema_failure_category)}",
          "contract=#{value(probe.contract_failure)}",
          "latency_ms=#{value(probe.latency_ms)}",
          "provider_elapsed_ms=#{value(probe.provider_elapsed_ms)}",
          "tps=#{value(probe.output_tokens_per_second)}",
          "input_tokens=#{value(probe.input_tokens)}",
          "output_tokens=#{value(probe.output_tokens)}",
          "cost_micros=#{value(probe.actual_cost_micros || probe.estimated_cost_micros)}"
        ]
        |> Enum.join(" ")
      )
    end)
  end

  defp print_report(_report, format) do
    Mix.raise("unsupported --format #{inspect(format)}; expected text or json")
  end

  defp raise_for(:missing_tenant_public_id), do: Mix.raise("Pass --tenant-public-id")
  defp raise_for(:tenant_inactive), do: Mix.raise("tenant is inactive")
  defp raise_for(:not_found), do: Mix.raise("tenant not found")
  defp raise_for(:missing_routes), do: Mix.raise("no OpenRouter routes configured")
  defp raise_for(:invalid_phase), do: Mix.raise("invalid --phase; expected planner,final_answer")

  defp raise_for(:invalid_healing_mode),
    do: Mix.raise("invalid --healing; expected on, off, or both")

  defp raise_for(:invalid_samples), do: Mix.raise("invalid --samples")

  defp raise_for({:unsupported_route_provider, route_id}) do
    Mix.raise("strict schema probe only supports OpenRouter routes; got #{route_id}")
  end

  defp raise_for(
         {:daily_attempt_budget_not_ready,
          %{
            current_daily_openrouter_attempts: current,
            required_provider_requests: required,
            daily_attempt_limit: limit
          }}
       ) do
    Mix.raise(
      "daily OpenRouter attempt budget is not ready: current=#{current} required=#{required} limit=#{limit}"
    )
  end

  defp raise_for(
         {:live_probe_attempt_limit_exceeded,
          %{required_provider_requests: required, max_live_attempts: max_live_attempts}}
       ) do
    Mix.raise(
      "live probe attempt guard exceeded: required=#{required} max_live_attempts=#{max_live_attempts}"
    )
  end

  defp raise_for({:error, reason}), do: raise_for(reason)
  defp raise_for(reason), do: Mix.raise("strict schema probe failed: #{inspect(reason)}")

  defp value(value) when value in [nil, ""], do: "-"
  defp value(value), do: value
end
