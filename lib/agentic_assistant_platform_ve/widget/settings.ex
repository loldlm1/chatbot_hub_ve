defmodule AgenticAssistantPlatformVe.Widget.Settings do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.LLM.LiveOpenRouter
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog
  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @positions ~w(bottom_right bottom_left)
  @llm_modes ~w(fake live_openrouter)
  @prompt_budget_modes ~w(8k 16k 32k)
  @openrouter_provider_strategies ~w(none weighted)
  @llm_response_retry_budget_min 0
  @llm_response_retry_budget_max 2
  @fixed_native_tool_rounds 3
  @live_llm_routes_max 10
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
    field :workflow_contract, :string, default: "planned_tool_answer"
    field :prompt_budget_mode, :string
    field :planner_reasoning_effort, :string, default: "medium"
    field :final_answer_reasoning_min_effort, :string, default: "medium"
    field :final_answer_reasoning_max_effort, :string, default: "high"
    field :llm_response_retry_budget, :integer, default: 1
    field :max_native_tool_rounds, :integer, default: @fixed_native_tool_rounds

    field :openrouter_provider_strategy, :string, default: "weighted"

    field :live_llm_routes, {:array, :string}, default: []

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

  def fixed_native_tool_rounds, do: @fixed_native_tool_rounds

  def live_llm_routes_max, do: @live_llm_routes_max

  def live_llm_daily_attempt_limit_label, do: "Daily live attempt cap"

  def live_llm_daily_attempt_limit_help do
    "Applies to tenant OpenRouter attempts for live QA and free-route paths in a UTC day. One shopper message can consume multiple LLM attempts; paid routes may also be governed by daily cost budgets."
  end

  def live_llm_daily_attempt_limit_scope do
    "tenant_openrouter_attempts_utc_day_when_live_qa_cap_applies"
  end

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
      workflow_contract: "planned_tool_answer",
      prompt_budget_mode: nil,
      planner_reasoning_effort: "medium",
      final_answer_reasoning_min_effort: "medium",
      final_answer_reasoning_max_effort: "high",
      llm_response_retry_budget: 1,
      max_native_tool_rounds: @fixed_native_tool_rounds,
      openrouter_provider_strategy: "weighted",
      live_llm_routes: [],
      live_llm_daily_attempt_limit: LiveOpenRouter.default_daily_attempt_limit(),
      metadata: %{}
    }
  end

  def changeset(settings, attrs, opts \\ []) do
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
      :workflow_contract,
      :prompt_budget_mode,
      :planner_reasoning_effort,
      :final_answer_reasoning_min_effort,
      :final_answer_reasoning_max_effort,
      :llm_response_retry_budget,
      :openrouter_provider_strategy,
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
    |> normalize_text(:workflow_contract)
    |> normalize_workflow_contract()
    |> normalize_optional_text(:prompt_budget_mode)
    |> normalize_text(:planner_reasoning_effort)
    |> normalize_text(:final_answer_reasoning_min_effort)
    |> normalize_text(:final_answer_reasoning_max_effort)
    |> normalize_text(:openrouter_provider_strategy)
    |> normalize_openrouter_provider_strategy()
    |> normalize_routes()
    |> normalize_prompts()
    |> put_change(:max_native_tool_rounds, @fixed_native_tool_rounds)
    |> maybe_sync_legacy_runtime_fields(opts)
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
      :workflow_contract,
      :planner_reasoning_effort,
      :final_answer_reasoning_min_effort,
      :final_answer_reasoning_max_effort,
      :llm_response_retry_budget,
      :max_native_tool_rounds,
      :openrouter_provider_strategy,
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
    |> validate_inclusion(:openrouter_provider_strategy, @openrouter_provider_strategies)
    |> maybe_validate_live_llm_routes(opts)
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
    |> check_constraint(:openrouter_provider_strategy,
      name: :widget_settings_openrouter_provider_strategy_check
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

  def route_cleanup_changeset(settings, routes, allowed_routes) when is_list(allowed_routes) do
    settings
    |> change()
    |> put_change(:live_llm_routes, RouteCatalog.normalize_route_ids(routes))
    |> validate_required([:live_llm_routes])
    |> validate_subset(:live_llm_routes, allowed_routes)
    |> validate_length(:live_llm_routes, min: 1, max: @live_llm_routes_max)
    |> check_constraint(:live_llm_routes,
      name: :widget_settings_live_llm_routes_nonempty_check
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

  defp maybe_validate_live_llm_routes(changeset, opts) do
    case Keyword.fetch(opts, :allowed_live_llm_routes) do
      {:ok, allowed_routes} when is_list(allowed_routes) ->
        validate_subset(changeset, :live_llm_routes, allowed_routes)

      :error ->
        changeset
    end
  end

  defp normalize_openrouter_provider_strategy(changeset) do
    update_change(changeset, :openrouter_provider_strategy, fn
      "capability_only" -> "none"
      "capability_throughput_price" -> "weighted"
      value -> value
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

  defp maybe_sync_legacy_runtime_fields(changeset, opts) do
    if Keyword.get(opts, :preserve_runtime_fields?, false) do
      changeset
    else
      sync_legacy_runtime_fields(changeset)
    end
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

      not is_nil(get_change(changeset, :workflow_contract)) or
          not is_nil(get_change(changeset, :live_llm_routes)) ->
        changeset
        |> maybe_put_runtime_profile_from_workflow()
        |> put_change(:llm_mode, live_mode(changeset))
        |> maybe_put_live_runtime_profile()

      get_change(changeset, :llm_mode) == "live_openrouter" ->
        changeset
        |> put_change(:workflow_contract, "planned_tool_answer")
        |> put_change(:runtime_profile, "live_production_like")

      get_change(changeset, :llm_mode) == "fake" ->
        changeset
        |> put_change(:workflow_contract, "planned_tool_answer")
        |> put_change(:runtime_profile, "demo")

      true ->
        changeset
    end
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

  defp normalize_workflow_contract(changeset) do
    case get_field(changeset, :workflow_contract) do
      "planned_answer" -> put_change(changeset, :workflow_contract, "planned_tool_answer")
      _workflow_contract -> changeset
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
