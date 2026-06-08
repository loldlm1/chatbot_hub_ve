defmodule ChatbotHubVe.Seeds do
  @moduledoc """
  Idempotent platform seed baseline.

  Seeds are intentionally limited to global LLM model catalog data. Operator
  login setup is handled by release bootstrap/reset from runtime environment.
  Tenant, widget, origin, and e-commerce connection setup remains owner-managed
  after deploy.
  """

  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.LLM.OpenRouterModel
  alias ChatbotHubVe.Repo

  @app :chatbot_hub_ve
  @seed_contract "phase51_sprint16_model_catalog"

  @static_models [
    %{
      model_id: "openai/gpt-5.4-nano",
      label: "OpenRouter GPT 5.4 Nano",
      catalog_position: 1,
      prompt_micros_per_million: 200_000,
      completion_micros_per_million: 1_250_000,
      context_length: 400_000,
      max_completion_tokens: 128_000,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "openai/gpt-oss-120b",
      label: "OpenRouter GPT OSS 120B",
      catalog_position: 2,
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "openai/gpt-oss-20b",
      label: "OpenRouter GPT OSS 20B",
      catalog_position: 3,
      prompt_micros_per_million: 30_000,
      completion_micros_per_million: 140_000,
      context_length: 131_072,
      max_completion_tokens: 131_072,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "deepseek/deepseek-v4-flash",
      label: "OpenRouter DeepSeek V4 Flash",
      catalog_position: 4,
      prompt_micros_per_million: 100_000,
      completion_micros_per_million: 200_000,
      context_length: 1_048_576,
      max_completion_tokens: 16_384,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "minimax/minimax-m2.7",
      label: "OpenRouter MiniMax M2.7",
      catalog_position: 5,
      prompt_micros_per_million: 260_000,
      completion_micros_per_million: 1_200_000,
      context_length: 204_800,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemini-3.1-flash-lite",
      label: "OpenRouter Gemini 3.1 Flash Lite",
      catalog_position: 6,
      prompt_micros_per_million: 250_000,
      completion_micros_per_million: 1_500_000,
      context_length: 1_048_576,
      max_completion_tokens: 65_536,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemma-4-26b-a4b-it",
      label: "OpenRouter Gemma 4 26B A4B",
      catalog_position: 7,
      prompt_micros_per_million: 60_000,
      completion_micros_per_million: 330_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    },
    %{
      model_id: "google/gemma-4-31b-it",
      label: "OpenRouter Gemma 4 31B",
      catalog_position: 8,
      prompt_micros_per_million: 130_000,
      completion_micros_per_million: 380_000,
      context_length: 131_072,
      max_completion_tokens: nil,
      metadata: %{"route_type" => "paid"}
    }
  ]

  @strict_capabilities %{
    "reasoning" => true,
    "tools" => true,
    "tool_choice" => true,
    "structured_outputs" => true,
    "response_format" => true
  }

  def run(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    Repo.transaction(fn ->
      now = Keyword.get_lazy(opts, :now, &utc_now/0)

      summaries =
        @static_models
        |> Enum.map(&seed_model(&1, now))

      %{
        model_catalog: %{
          seeded_count: length(summaries),
          created_count: Enum.count(summaries, &(&1.status == "created")),
          updated_count: Enum.count(summaries, &(&1.status == "updated")),
          route_count: length(OpenRouterCatalog.tenant_selectable_route_ids()),
          route_ids: OpenRouterCatalog.tenant_selectable_route_ids(),
          runtime_models: runtime_openrouter_models()
        }
      }
    end)
    |> case do
      {:ok, summary} -> {:ok, summary}
      {:error, reason} -> {:error, reason}
    end
  end

  def run!(opts \\ []) do
    case run(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def print_summary({:ok, summary}), do: print_summary(summary)

  def print_summary(%{} = summary) do
    catalog = summary.model_catalog

    IO.puts("Seed summary:")
    IO.puts("  model_catalog.seeded_count: #{catalog.seeded_count}")
    IO.puts("  model_catalog.created_count: #{catalog.created_count}")
    IO.puts("  model_catalog.updated_count: #{catalog.updated_count}")
    IO.puts("  model_catalog.route_count: #{catalog.route_count}")
    IO.puts("  model_catalog.routes: #{Enum.join(catalog.route_ids, ",")}")

    :ok
  end

  defp seed_model(attrs, now) do
    attrs = model_attrs(attrs, now)

    case Repo.get_by(OpenRouterModel, model_id: attrs.model_id) do
      %OpenRouterModel{} = model ->
        model
        |> OpenRouterModel.changeset(attrs)
        |> Repo.update!()

        %{status: "updated", model_id: attrs.model_id}

      nil ->
        %OpenRouterModel{}
        |> OpenRouterModel.changeset(attrs)
        |> Repo.insert!()

        %{status: "created", model_id: attrs.model_id}
    end
  end

  defp model_attrs(attrs, now) do
    attrs
    |> Map.merge(%{
      status: "validated",
      enabled: true,
      validation_attempt_count: 1,
      currency: "USD",
      capabilities: @strict_capabilities,
      metadata: Map.merge(%{"seeded_from" => @seed_contract}, Map.fetch!(attrs, :metadata)),
      validated_at: now
    })
  end

  defp runtime_openrouter_models do
    openrouter_config =
      @app
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])

    openrouter_config
    |> Keyword.get(:models, [])
    |> List.wrap()
    |> Kernel.++(List.wrap(Keyword.get(openrouter_config, :optional_models, [])))
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp utc_now, do: DateTime.utc_now(:second)

  defp format_error(%Ecto.Changeset{} = changeset) do
    "Seed changeset failed for #{inspect(changeset.data.__struct__)}: #{inspect(changeset.errors)}"
  end

  defp format_error(reason), do: "Seed failed: #{inspect(reason)}"
end
