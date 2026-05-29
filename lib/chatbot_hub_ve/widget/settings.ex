defmodule ChatbotHubVe.Widget.Settings do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.Tenants.Tenant

  @positions ~w(bottom_right bottom_left)
  @llm_modes ~w(fake live_openrouter)
  @prompt_budget_modes ~w(8k 16k 32k)
  @openrouter_provider_strategies ~w(capability_only capability_throughput_price)
  @llm_response_retry_budget_min 0
  @llm_response_retry_budget_max 2
  @max_native_tool_rounds_min 0
  @max_native_tool_rounds_max 3
  @live_llm_routes_max 10
  @default_openrouter_model_fallbacks [
    "openai/gpt-oss-120b",
    "openai/gpt-oss-20b",
    "google/gemma-4-26b-a4b-it"
  ]
  @default_prompts [
    "Busco un producto especifico",
    "Que opciones me recomiendas?",
    "Necesito saber disponibilidad"
  ]

  schema "widget_settings" do
    field :enabled, :boolean, default: true
    field :position, :string, default: "bottom_right"
    field :primary_color, :string, default: "#0F8FA3"
    field :launcher_label, :string, default: "Asistente IA"

    field :welcome_message,
          :string,
          default:
            "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas."

    field :input_placeholder, :string, default: "Pregunta por productos..."
    field :suggested_prompts, {:array, :string}, default: @default_prompts
    field :locale, :string, default: "es-VE"
    field :tone, :string, default: "venezuelan_ecommerce_support"
    field :avatar_url, :string
    field :llm_mode, :string, default: "fake"
    field :runtime_profile, :string, default: "demo"
    field :live_llm_model, :string, default: LiveOpenRouter.default_free_model()
    field :workflow_contract, :string, default: "planned_answer"
    field :prompt_budget_mode, :string
    field :planner_reasoning_effort, :string, default: "medium"
    field :final_answer_reasoning_min_effort, :string, default: "medium"
    field :final_answer_reasoning_max_effort, :string, default: "high"
    field :llm_response_retry_budget, :integer, default: 1
    field :max_native_tool_rounds, :integer, default: 3

    field :openrouter_model_fallbacks, {:array, :string},
      default: @default_openrouter_model_fallbacks

    field :openrouter_provider_strategy, :string, default: "capability_throughput_price"
    field :openrouter_fallback_provider_strategy, :string, default: "capability_throughput_price"

    field :live_llm_routes, {:array, :string},
      default: ["openrouter/" <> LiveOpenRouter.default_free_model()]

    field :live_llm_daily_attempt_limit, :integer,
      default: LiveOpenRouter.default_daily_attempt_limit()

    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def positions, do: @positions
  def llm_modes, do: @llm_modes
  def workflow_contracts, do: Workflow.contracts()
  def live_llm_routes, do: RouteCatalog.route_ids()
  def prompt_budget_modes, do: @prompt_budget_modes
  def reasoning_efforts, do: ReasoningPolicy.efforts()
  def openrouter_provider_strategies, do: @openrouter_provider_strategies

  def llm_response_retry_budget_range,
    do: @llm_response_retry_budget_min..@llm_response_retry_budget_max

  def max_native_tool_rounds_range,
    do: @max_native_tool_rounds_min..@max_native_tool_rounds_max

  def openrouter_model_fallbacks, do: @default_openrouter_model_fallbacks
  def openrouter_model_options, do: ModelCatalog.strict_openrouter_model_options()
  def live_llm_routes_max, do: @live_llm_routes_max

  def default_attrs do
    %{
      enabled: true,
      position: "bottom_right",
      primary_color: "#0F8FA3",
      launcher_label: "Asistente IA",
      welcome_message:
        "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas.",
      input_placeholder: "Pregunta por productos...",
      suggested_prompts: @default_prompts,
      locale: "es-VE",
      tone: "venezuelan_ecommerce_support",
      avatar_url: nil,
      llm_mode: "fake",
      runtime_profile: "demo",
      live_llm_model: LiveOpenRouter.default_free_model(),
      workflow_contract: "planned_answer",
      prompt_budget_mode: nil,
      planner_reasoning_effort: "medium",
      final_answer_reasoning_min_effort: "medium",
      final_answer_reasoning_max_effort: "high",
      llm_response_retry_budget: 1,
      max_native_tool_rounds: 3,
      openrouter_model_fallbacks: @default_openrouter_model_fallbacks,
      openrouter_provider_strategy: "capability_throughput_price",
      openrouter_fallback_provider_strategy: "capability_throughput_price",
      live_llm_routes: ["openrouter/" <> LiveOpenRouter.default_free_model()],
      live_llm_daily_attempt_limit: LiveOpenRouter.default_daily_attempt_limit(),
      metadata: %{}
    }
  end

  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [
      :enabled,
      :position,
      :primary_color,
      :launcher_label,
      :welcome_message,
      :input_placeholder,
      :suggested_prompts,
      :locale,
      :tone,
      :avatar_url,
      :llm_mode,
      :runtime_profile,
      :live_llm_model,
      :workflow_contract,
      :prompt_budget_mode,
      :planner_reasoning_effort,
      :final_answer_reasoning_min_effort,
      :final_answer_reasoning_max_effort,
      :llm_response_retry_budget,
      :max_native_tool_rounds,
      :openrouter_model_fallbacks,
      :openrouter_provider_strategy,
      :openrouter_fallback_provider_strategy,
      :live_llm_routes,
      :live_llm_daily_attempt_limit,
      :metadata
    ])
    |> normalize_text(:launcher_label)
    |> normalize_text(:welcome_message)
    |> normalize_text(:input_placeholder)
    |> normalize_text(:locale)
    |> normalize_text(:tone)
    |> normalize_text(:avatar_url)
    |> normalize_text(:llm_mode)
    |> normalize_text(:runtime_profile)
    |> normalize_text(:live_llm_model)
    |> normalize_text(:workflow_contract)
    |> normalize_optional_text(:prompt_budget_mode)
    |> normalize_text(:planner_reasoning_effort)
    |> normalize_text(:final_answer_reasoning_min_effort)
    |> normalize_text(:final_answer_reasoning_max_effort)
    |> normalize_text(:openrouter_provider_strategy)
    |> normalize_openrouter_model_fallbacks()
    |> normalize_routes()
    |> normalize_prompts()
    |> sync_legacy_runtime_fields()
    |> validate_required([
      :tenant_id,
      :enabled,
      :position,
      :primary_color,
      :launcher_label,
      :welcome_message,
      :input_placeholder,
      :suggested_prompts,
      :locale,
      :tone,
      :llm_mode,
      :runtime_profile,
      :live_llm_model,
      :workflow_contract,
      :planner_reasoning_effort,
      :final_answer_reasoning_min_effort,
      :final_answer_reasoning_max_effort,
      :llm_response_retry_budget,
      :max_native_tool_rounds,
      :openrouter_model_fallbacks,
      :openrouter_provider_strategy,
      :openrouter_fallback_provider_strategy,
      :live_llm_routes,
      :live_llm_daily_attempt_limit
    ])
    |> validate_inclusion(:position, @positions)
    |> validate_inclusion(:llm_mode, @llm_modes)
    |> validate_inclusion(:workflow_contract, Workflow.contracts())
    |> validate_optional_inclusion(:prompt_budget_mode, @prompt_budget_modes)
    |> validate_inclusion(:planner_reasoning_effort, ReasoningPolicy.efforts())
    |> validate_inclusion(:final_answer_reasoning_min_effort, ReasoningPolicy.efforts())
    |> validate_inclusion(:final_answer_reasoning_max_effort, ReasoningPolicy.efforts())
    |> validate_reasoning_bounds()
    |> validate_number(:llm_response_retry_budget,
      greater_than_or_equal_to: @llm_response_retry_budget_min,
      less_than_or_equal_to: @llm_response_retry_budget_max
    )
    |> validate_number(:max_native_tool_rounds,
      greater_than_or_equal_to: @max_native_tool_rounds_min,
      less_than_or_equal_to: @max_native_tool_rounds_max
    )
    |> validate_inclusion(:openrouter_provider_strategy, @openrouter_provider_strategies)
    |> validate_inclusion(:openrouter_fallback_provider_strategy, @openrouter_provider_strategies)
    |> validate_subset(:openrouter_model_fallbacks, ModelCatalog.strict_openrouter_model_ids())
    |> validate_length(:openrouter_model_fallbacks, min: 1, max: 5)
    |> validate_subset(:live_llm_routes, live_llm_routes())
    |> validate_length(:live_llm_routes, min: 1, max: @live_llm_routes_max)
    |> validate_number(:live_llm_daily_attempt_limit,
      greater_than_or_equal_to: 1,
      less_than_or_equal_to: LiveOpenRouter.max_daily_attempt_limit()
    )
    |> validate_format(:primary_color, ~r/^#[0-9A-Fa-f]{6}$/)
    |> update_change(:primary_color, &String.upcase/1)
    |> validate_length(:launcher_label, min: 2, max: 48)
    |> validate_length(:welcome_message, min: 2, max: 220)
    |> validate_length(:input_placeholder, min: 2, max: 80)
    |> validate_length(:locale, min: 2, max: 16)
    |> validate_length(:tone, min: 2, max: 80)
    |> validate_avatar_url()
    |> validate_prompts()
    |> unique_constraint(:tenant_id)
    |> foreign_key_constraint(:tenant_id)
    |> check_constraint(:position, name: :widget_settings_position_check)
    |> check_constraint(:primary_color, name: :widget_settings_primary_color_check)
    |> check_constraint(:llm_mode, name: :widget_settings_llm_mode_check)
    |> check_constraint(:live_llm_model, name: :widget_settings_live_llm_model_check)
    |> check_constraint(:workflow_contract, name: :widget_settings_workflow_contract_check)
    |> check_constraint(:prompt_budget_mode, name: :widget_settings_prompt_budget_mode_check)
    |> check_constraint(:planner_reasoning_effort,
      name: :widget_settings_planner_reasoning_effort_check
    )
    |> check_constraint(:final_answer_reasoning_min_effort,
      name: :widget_settings_final_answer_reasoning_min_effort_check
    )
    |> check_constraint(:final_answer_reasoning_max_effort,
      name: :widget_settings_final_answer_reasoning_max_effort_check
    )
    |> check_constraint(:final_answer_reasoning_min_effort,
      name: :widget_settings_final_answer_reasoning_bounds_check
    )
    |> check_constraint(:openrouter_model_fallbacks,
      name: :widget_settings_openrouter_model_fallbacks_nonempty_check
    )
    |> check_constraint(:openrouter_provider_strategy,
      name: :widget_settings_openrouter_provider_strategy_check
    )
    |> check_constraint(:openrouter_fallback_provider_strategy,
      name: :widget_settings_openrouter_fallback_provider_strategy_check
    )
    |> check_constraint(:llm_response_retry_budget,
      name: :widget_settings_llm_response_retry_budget_check
    )
    |> check_constraint(:max_native_tool_rounds,
      name: :widget_settings_max_native_tool_rounds_check
    )
    |> check_constraint(:live_llm_routes,
      name: :widget_settings_live_llm_routes_nonempty_check
    )
    |> check_constraint(:live_llm_daily_attempt_limit,
      name: :widget_settings_live_llm_daily_attempt_limit_check
    )
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp normalize_optional_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> nil
          value -> value
        end

      value ->
        value
    end)
  end

  defp validate_optional_inclusion(changeset, field, allowed) do
    validate_change(changeset, field, fn ^field, value ->
      if is_nil(value) or value in allowed, do: [], else: [{field, "is invalid"}]
    end)
  end

  defp normalize_prompts(changeset) do
    update_change(changeset, :suggested_prompts, fn
      prompts when is_list(prompts) ->
        prompts
        |> Enum.map(fn
          prompt when is_binary(prompt) -> String.trim(prompt)
          prompt -> prompt
        end)
        |> Enum.reject(&(&1 in ["", nil]))

      prompts ->
        prompts
    end)
  end

  defp normalize_routes(changeset) do
    update_change(changeset, :live_llm_routes, fn
      routes when is_list(routes) -> RouteCatalog.normalize_route_ids(routes)
      routes -> routes
    end)
  end

  defp normalize_openrouter_model_fallbacks(changeset) do
    update_change(changeset, :openrouter_model_fallbacks, fn
      models when is_list(models) ->
        models
        |> Enum.filter(&is_binary/1)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()

      models ->
        models
    end)
  end

  defp validate_reasoning_bounds(changeset) do
    validate_change(changeset, :final_answer_reasoning_min_effort, fn
      :final_answer_reasoning_min_effort, min_effort ->
        max_effort = get_field(changeset, :final_answer_reasoning_max_effort)

        if ReasoningPolicy.compare_efforts(min_effort, max_effort) in [:lt, :eq] do
          []
        else
          [final_answer_reasoning_min_effort: "must be less than or equal to max effort"]
        end
    end)
  end

  defp sync_legacy_runtime_fields(changeset) do
    cond do
      get_change(changeset, :runtime_profile) ->
        changeset
        |> put_change(
          :workflow_contract,
          Workflow.from_legacy_profile(get_field(changeset, :runtime_profile))
        )
        |> put_change(:llm_mode, legacy_profile_mode(changeset))

      get_change(changeset, :live_llm_model) ->
        changeset
        |> put_change(:live_llm_routes, [
          RouteCatalog.from_legacy_model(get_field(changeset, :live_llm_model))
        ])
        |> put_change(:llm_mode, "live_openrouter")

      not is_nil(get_change(changeset, :workflow_contract)) or
          not is_nil(get_change(changeset, :live_llm_routes)) ->
        changeset
        |> maybe_put_runtime_profile_from_workflow()
        |> maybe_put_live_model_from_routes()
        |> put_change(:llm_mode, live_mode(changeset))
        |> maybe_put_live_runtime_profile()

      get_change(changeset, :llm_mode) == "live_openrouter" ->
        changeset
        |> put_change(:workflow_contract, "planned_answer")
        |> put_change(:runtime_profile, "live_production_like")

      get_change(changeset, :llm_mode) == "fake" ->
        changeset
        |> put_change(:workflow_contract, "planned_answer")
        |> put_change(:runtime_profile, "demo")

      true ->
        changeset
    end
  end

  defp first_legacy_model(changeset) do
    changeset
    |> get_field(:live_llm_routes, [])
    |> List.first()
    |> RouteCatalog.legacy_model()
  end

  defp maybe_put_runtime_profile_from_workflow(changeset) do
    if get_change(changeset, :workflow_contract) do
      put_change(
        changeset,
        :runtime_profile,
        Workflow.legacy_profile(get_field(changeset, :workflow_contract))
      )
    else
      changeset
    end
  end

  defp maybe_put_live_model_from_routes(changeset) do
    if get_change(changeset, :live_llm_routes) do
      put_change(changeset, :live_llm_model, first_legacy_model(changeset))
    else
      changeset
    end
  end

  defp maybe_put_live_runtime_profile(changeset) do
    if get_change(changeset, :llm_mode) == "live_openrouter" do
      put_change(changeset, :runtime_profile, "live_production_like")
    else
      changeset
    end
  end

  defp live_mode(changeset) do
    if get_field(changeset, :llm_mode) == "fake" and
         is_nil(get_change(changeset, :live_llm_routes)) do
      "fake"
    else
      "live_openrouter"
    end
  end

  defp legacy_profile_mode(changeset) do
    case get_field(changeset, :runtime_profile) do
      "demo" -> "fake"
      _profile -> "live_openrouter"
    end
  end

  defp validate_prompts(changeset) do
    validate_change(changeset, :suggested_prompts, fn :suggested_prompts, prompts ->
      cond do
        not is_list(prompts) ->
          [suggested_prompts: "must be a list"]

        length(prompts) > 4 ->
          [suggested_prompts: "must include at most 4 prompts"]

        Enum.any?(prompts, &(not is_binary(&1))) ->
          [suggested_prompts: "must include only text prompts"]

        Enum.any?(prompts, &(String.length(&1) > 80)) ->
          [suggested_prompts: "must keep each prompt under 80 characters"]

        true ->
          []
      end
    end)
  end

  defp validate_avatar_url(changeset) do
    validate_change(changeset, :avatar_url, fn :avatar_url, value ->
      cond do
        value in [nil, ""] ->
          []

        String.length(value) > 500 ->
          [avatar_url: "must be at most 500 characters"]

        valid_https_url?(value) ->
          []

        true ->
          [avatar_url: "must be an https URL"]
      end
    end)
  end

  defp valid_https_url?(value) do
    uri = URI.parse(value)

    uri.scheme == "https" and is_binary(uri.host) and uri.host != "" and
      uri.userinfo in [nil, ""]
  end
end
