defmodule Mix.Tasks.Openrouter.Benchmark do
  use Mix.Task

  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.CostEstimator
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @shortdoc "Runs a manual OpenRouter benchmark"
  @requirements ["app.start"]
  @prompt_file "priv/benchmarks/openrouter_phase_8_prompts.json"

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [dry_run: :boolean, models: :string, limit: :integer],
        aliases: [d: :dry_run, m: :models, l: :limit]
      )

    dry_run? = Keyword.get(opts, :dry_run, false)
    models = models(opts)
    prompts = prompts(opts)

    if dry_run? or api_key_present?() do
      Enum.each(prompts, &run_prompt(&1, models, dry_run?))
    else
      Mix.raise("OPENROUTER_API_KEY is required unless --dry-run is passed")
    end
  end

  defp run_prompt(prompt, models, true) do
    request = request(prompt["prompt"])
    {:ok, estimate} = CostEstimator.estimate_request(request, models)

    Mix.shell().info(
      "[dry-run] #{prompt["id"]}: models=#{Enum.join(models, ",")} estimated_cost_micros=#{estimate.estimated_cost_micros}"
    )
  end

  defp run_prompt(prompt, models, false) do
    started_at = System.monotonic_time(:millisecond)
    request = request(prompt["prompt"])

    case LLM.complete(request, provider: :openrouter, models: models) do
      {:ok, response} ->
        latency_ms = System.monotonic_time(:millisecond) - started_at

        Mix.shell().info(
          "#{prompt["id"]}: model=#{response.model} latency_ms=#{latency_ms} input_tokens=#{response.usage.input_tokens} output_tokens=#{response.usage.output_tokens} estimated_cost_micros=#{response.usage.estimated_cost_micros}"
        )

      {:error, error} ->
        Mix.shell().error("#{prompt["id"]}: failed type=#{error.type} message=#{error.message}")
    end
  end

  defp request(prompt) do
    scope = %Scope{
      tenant_id: 0,
      tenant_public_id: "ten_benchmark",
      status: "active",
      tier: "internal"
    }

    Request.new!(scope, %{
      session_public_id: "chat_sess_benchmark",
      messages: [
        Message.new!(
          :system,
          """
          <benchmark_contract>
          Responde en espanol claro para soporte e-commerce en Venezuela.
          </benchmark_contract>
          """
          |> String.trim()
        ),
        Message.new!(:user, prompt)
      ],
      max_output_tokens: 500
    })
  end

  defp prompts(opts) do
    limit = Keyword.get(opts, :limit, 5)

    @prompt_file
    |> File.read!()
    |> Jason.decode!()
    |> Enum.take(limit)
  end

  defp models(opts) do
    case Keyword.get(opts, :models) do
      value when is_binary(value) and value != "" ->
        value
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)

      _other ->
        :agentic_assistant_platform_ve
        |> Application.get_env(:llm, [])
        |> Keyword.get(:openrouter, [])
        |> Keyword.fetch!(:models)
    end
  end

  defp api_key_present? do
    :agentic_assistant_platform_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:api_key)
    |> case do
      value when is_binary(value) and value != "" -> true
      _other -> false
    end
  end
end
