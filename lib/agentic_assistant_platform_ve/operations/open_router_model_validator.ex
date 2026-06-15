defmodule AgenticAssistantPlatformVe.Operations.OpenRouterModelValidator do
  @moduledoc """
  Automated admission gate for global OpenRouter catalog models.

  All persisted output is safe operator metadata: step statuses, request-shape
  booleans, provider labels, failure categories, counts, and hashes. Raw prompts,
  raw provider bodies, credentials, tokens, and customer text are not stored.
  """

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.LiveOpenRouter
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterMetadata
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderRanking
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.MetadataClient
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.Plugins
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RequestBuilder
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.Operations.StrictSchemaReport
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @metadata_step "metadata"
  @planner_step "strict_planner_schema"
  @evidence_review_step "strict_evidence_review_schema"
  @final_step "strict_final_answer_schema"
  @native_tool_step "native_tool"
  @workflow_step "real_workflow"

  def validate(model, opts \\ [])

  def validate(%OpenRouterModel{} = model, opts) do
    state = %{
      model: model,
      model_id: model.model_id,
      model_attrs: %{},
      endpoint_attrs: [],
      compatible_provider_slugs: [],
      step_summaries: %{},
      chat_session_id: nil
    }

    with {:ok, state} <- metadata_gate(state, opts),
         {:ok, state} <- strict_schema_gate(state, :planner, opts),
         {:ok, state} <- strict_schema_gate(state, :evidence_review, opts),
         {:ok, state} <- strict_schema_gate(state, :final_answer, opts),
         {:ok, state} <- native_tool_gate(state, opts),
         {:ok, state} <- workflow_gate(state, opts) do
      {:ok, success_result(state)}
    end
  end

  def validate(_model, _opts) do
    {:error, failure("invalid_model", "OpenRouter model validation received an invalid model.")}
  end

  def failure(code, message, step \\ "validation", step_summaries \\ %{}, metadata \\ %{}) do
    %{
      code: safe_code(code),
      message: Error.sanitize_message(message),
      step_summaries: step_summaries,
      metadata:
        metadata
        |> Map.new(fn {key, value} -> {to_string(key), safe_metadata_value(value)} end)
        |> Map.put("failed_step", step)
    }
  end

  defp metadata_gate(%{} = state, opts) do
    client = Keyword.get(opts, :metadata_client, MetadataClient)

    with {:ok, model_payload} <- client.fetch_model(state.model_id, metadata_opts(opts)),
         {:ok, normalized_model} <- normalize_model(model_payload),
         :ok <- ensure_usable_model_metadata(normalized_model),
         {:ok, endpoint_payloads} <-
           client.list_model_endpoints(state.model_id, metadata_opts(opts)),
         {:ok, endpoint_attrs, ranking} <- normalize_endpoint_attrs(endpoint_payloads),
         :ok <- ensure_compatible_endpoints(endpoint_attrs),
         {:ok, %{model: model, provider_endpoints: endpoints}} <-
           OpenRouterCatalog.sync_metadata(state.model, normalized_model, endpoint_attrs) do
      compatible_provider_slugs =
        endpoints
        |> Enum.filter(& &1.eligible)
        |> Enum.map(& &1.provider_slug)
        |> Enum.uniq()

      state =
        state
        |> Map.put(:model, model)
        |> Map.put(:model_attrs, normalized_model)
        |> Map.put(:endpoint_attrs, endpoint_attrs)
        |> Map.put(:compatible_provider_slugs, compatible_provider_slugs)
        |> put_step(@metadata_step, %{
          "status" => "passed",
          "endpoint_count" => length(endpoint_attrs),
          "compatible_endpoint_count" => length(compatible_provider_slugs),
          "ranked_provider_count" => length(ranking.order),
          "degraded" => ranking.degraded?
        })

      {:ok, state}
    else
      {:error, %Error{type: :invalid_request, metadata: %{"status" => 404}}} ->
        {:error,
         fail_step(
           state,
           @metadata_step,
           "metadata_model_not_found",
           "OpenRouter model id was not found."
         )}

      {:error, %Error{} = error} ->
        {:error,
         fail_step(
           state,
           @metadata_step,
           "metadata_request_failed",
           error.message,
           %{"failure_category" => Error.failure_category(error)}
         )}

      {:error, reason} ->
        {:error, metadata_failure(state, reason)}
    end
  end

  defp strict_schema_gate(%{} = state, phase, opts) do
    case Keyword.get(opts, :strict_schema_runner) do
      runner when is_function(runner, 3) ->
        run_injected_gate(state, strict_step_name(phase), fn -> runner.(state, phase, opts) end)

      _runner ->
        do_strict_schema_gate(state, phase, opts)
    end
  end

  defp do_strict_schema_gate(%{} = state, phase, opts) do
    step = strict_step_name(phase)
    request = strict_schema_request(state.model_id, phase)
    llm_opts = strict_schema_llm_opts(state, opts)

    with {:ok, body} <- RequestBuilder.build(request, llm_opts),
         :ok <- ensure_strict_schema_body(body),
         {:ok, %Response{} = response} <- LLM.complete(request, llm_opts),
         :ok <- validate_structured_response(response, phase) do
      {:ok,
       put_step(state, step, %{
         "status" => "passed",
         "schema" => Atom.to_string(phase),
         "selected_model" => response.model,
         "selected_provider" => selected_provider_label(response.metadata),
         "input_tokens" => response.usage.input_tokens || 0,
         "output_tokens" => response.usage.output_tokens || 0,
         "response_format_sent" => true,
         "structured_outputs_sent" => true,
         "provider_require_parameters" => true,
         "response_healing_requested" => true
       })}
    else
      {:error, %Error{} = error} ->
        {:error,
         fail_step(state, step, "#{step}_failed", error.message, %{
           "failure_category" => Error.failure_category(error),
           "contract_failure" => error.metadata["contract_failure"],
           "selected_provider" => selected_provider_label(error.metadata)
         })}

      {:error, reason} ->
        {:error, fail_step(state, step, "#{step}_failed", inspect(reason))}
    end
  end

  defp native_tool_gate(%{} = state, opts) do
    case Keyword.get(opts, :native_tool_runner) do
      runner when is_function(runner, 2) ->
        run_injected_gate(state, @native_tool_step, fn -> runner.(state, opts) end)

      _runner ->
        do_native_tool_gate(state, opts)
    end
  end

  defp do_native_tool_gate(%{} = state, opts) do
    request = native_tool_request(state.model_id)
    llm_opts = native_tool_llm_opts(state, opts)

    with {:ok, body} <- RequestBuilder.build(request, llm_opts),
         :ok <- ensure_native_tool_body(body),
         {:ok, %Response{} = response} <- LLM.complete(request, llm_opts),
         :ok <- ensure_tool_call(response),
         :ok <- ensure_selected_provider_compatible(response, state.compatible_provider_slugs) do
      {:ok,
       put_step(state, @native_tool_step, %{
         "status" => "passed",
         "tool_call_count" => length(response.tool_calls),
         "selected_model" => response.model,
         "selected_provider" => selected_provider_label(response.metadata),
         "provider_require_parameters" => true
       })}
    else
      {:error, %Error{} = error} ->
        {:error,
         fail_step(state, @native_tool_step, "native_tool_failed", error.message, %{
           "failure_category" => Error.failure_category(error),
           "contract_failure" => error.metadata["contract_failure"],
           "selected_provider" => selected_provider_label(error.metadata)
         })}

      {:error, reason} ->
        {:error, fail_step(state, @native_tool_step, "native_tool_failed", inspect(reason))}
    end
  end

  defp workflow_gate(%{} = state, opts) do
    case Keyword.get(opts, :workflow_runner) do
      runner when is_function(runner, 2) ->
        run_injected_gate(state, @workflow_step, fn -> runner.(state, opts) end)

      _runner ->
        do_workflow_gate(state, opts)
    end
  end

  defp do_workflow_gate(%{} = state, opts) do
    with {:ok, scope} <- validation_scope(opts),
         {:ok, session} <- validation_session(scope) do
      state
      |> Map.put(:chat_session_id, session.id)
      |> do_workflow_gate_with_session(scope, session, opts)
    else
      {:error, %Error{} = error} ->
        {:error,
         fail_step(state, @workflow_step, "workflow_gate_failed", error.message, %{
           "failure_category" => Error.failure_category(error),
           "contract_failure" => error.metadata["contract_failure"]
         })}

      {:error, reason} ->
        {:error, fail_step(state, @workflow_step, "workflow_gate_failed", inspect(reason))}
    end
  end

  defp do_workflow_gate_with_session(%{} = state, %Scope{} = scope, session, opts) do
    with {:ok, result} <- run_validation_workflow(scope, session, state, opts),
         {:ok, report} <- StrictSchemaReport.run(chat_session_public_id: session.public_id),
         :ok <- ensure_workflow_report(report, state.model_id, opts) do
      {:ok,
       state
       |> put_step(@workflow_step, %{
         "status" => "passed",
         "chat_session_public_id" => session.public_id,
         "attempt_count" => length(result.attempts || []),
         "workflow_phases" => Map.keys(report.summary.workflow_phases) |> Enum.sort(),
         "required_workflow_phases" => required_workflow_phases(opts),
         "planner_stages" => Map.keys(report.summary.planner_stages) |> Enum.sort(),
         "required_planner_stages" => required_workflow_planner_stages(opts),
         "hidden_model_fallback_count" => report.summary.hidden_model_fallback_count,
         "native_tool_orchestration" => validation_workflow_native_tools?(opts),
         "max_native_tool_rounds" => 3,
         "max_planner_attempts" => 3
       })}
    else
      {:error, %{reason: %Error{} = error, attempts: attempts}} ->
        {:error,
         fail_step(state, @workflow_step, "workflow_gate_failed", error.message, %{
           "failure_category" => Error.failure_category(error),
           "contract_failure" => error.metadata["contract_failure"],
           "attempt_count" => length(attempts || [])
         })}

      {:error, %Error{} = error} ->
        {:error,
         fail_step(state, @workflow_step, "workflow_gate_failed", error.message, %{
           "failure_category" => Error.failure_category(error),
           "contract_failure" => error.metadata["contract_failure"]
         })}

      {:error, reason} ->
        {:error, fail_step(state, @workflow_step, "workflow_gate_failed", inspect(reason))}
    end
  end

  defp success_result(%{} = state) do
    %{
      model_attrs: state.model_attrs,
      validation_run_attrs: %{
        chat_session_id: state.chat_session_id,
        step_summaries: state.step_summaries,
        metadata: %{
          "validator" => "open_router_model_validator",
          "compatible_provider_slugs" => state.compatible_provider_slugs
        }
      }
    }
  end

  defp normalize_model(model_payload) do
    case OpenRouterMetadata.normalize_model(model_payload) do
      %{model_id: model_id} = model when is_binary(model_id) and model_id != "" -> {:ok, model}
      _model -> {:error, :invalid_model_metadata}
    end
  end

  defp ensure_usable_model_metadata(model) do
    required = [
      model.prompt_micros_per_million,
      model.completion_micros_per_million,
      model.context_length
    ]

    if Enum.any?(required, &is_nil/1), do: {:error, :unusable_model_metadata}, else: :ok
  end

  defp normalize_endpoint_attrs(endpoint_payloads) when is_list(endpoint_payloads) do
    endpoints =
      endpoint_payloads
      |> OpenRouterMetadata.normalize_endpoints()
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.provider_slug)

    ranking = OpenRouterProviderRanking.rank(endpoints)
    ranked_by_slug = Map.new(ranking.ranked_endpoints, &{&1.provider_slug, &1})

    endpoint_attrs =
      Enum.map(endpoints, fn endpoint ->
        ranked = Map.get(ranked_by_slug, endpoint.provider_slug)

        endpoint
        |> Map.drop([:missing_parameters, :score_explanation])
        |> Map.put(:weighted_score, ranked && ranked.weighted_score)
        |> put_score_explanation(ranked)
      end)

    {:ok, endpoint_attrs, ranking}
  end

  defp normalize_endpoint_attrs(_endpoint_payloads), do: {:error, :invalid_endpoint_metadata}

  defp put_score_explanation(endpoint, nil), do: endpoint

  defp put_score_explanation(endpoint, ranked) do
    snapshot = endpoint.metadata_snapshot || %{}

    snapshot =
      if ranked.score_explanation do
        Map.put(snapshot, "score_explanation", ranked.score_explanation)
      else
        snapshot
      end

    Map.put(endpoint, :metadata_snapshot, snapshot)
  end

  defp ensure_compatible_endpoints(endpoint_attrs) do
    if Enum.any?(endpoint_attrs, & &1.eligible) do
      :ok
    else
      {:error, :no_compatible_endpoints}
    end
  end

  defp metadata_failure(state, :invalid_model_metadata) do
    fail_step(
      state,
      @metadata_step,
      "metadata_invalid_model_payload",
      "OpenRouter model metadata was invalid."
    )
  end

  defp metadata_failure(state, :unusable_model_metadata) do
    fail_step(
      state,
      @metadata_step,
      "metadata_unusable_model",
      "OpenRouter model pricing or context metadata was incomplete."
    )
  end

  defp metadata_failure(state, :invalid_endpoint_metadata) do
    fail_step(
      state,
      @metadata_step,
      "metadata_invalid_endpoint_payload",
      "OpenRouter endpoint metadata was invalid."
    )
  end

  defp metadata_failure(state, :no_compatible_endpoints) do
    fail_step(
      state,
      @metadata_step,
      "metadata_no_compatible_endpoints",
      "No OpenRouter endpoint supports the required hard parameters."
    )
  end

  defp metadata_failure(state, reason) do
    fail_step(state, @metadata_step, "metadata_failed", inspect(reason))
  end

  defp strict_schema_request(model_id, phase) do
    Request.new!(probe_scope(), %{
      session_public_id: "chat_sess_openrouter_model_validation_#{phase}",
      model: model_id,
      messages: strict_messages(phase),
      max_output_tokens: 640,
      metadata: %{
        "workflow_phase" => workflow_phase(phase),
        "validation_planner_stage" => planner_stage_for_phase(phase),
        "reasoning" => %{effort: "medium", exclude: true},
        "response_format" => response_format(phase)
      }
    })
  end

  defp strict_messages(:planner) do
    [
      Message.new!(:system, PromptBuilder.planner_prompt()),
      Message.new!(:user, "Hola")
    ]
  end

  defp strict_messages(:evidence_review) do
    [
      Message.new!(:system, PromptBuilder.planner_prompt("evidence_review")),
      Message.new!(
        :user,
        "La busqueda normalizada devolvio cinco productos generales de limpieza. Decide si coinciden con manchas oscuras de sarro en una poceta, si debes refinar la consulta o si debes pedir aclaracion."
      )
    ]
  end

  defp strict_messages(:final_answer) do
    [
      Message.new!(:system, PromptBuilder.system_prompt()),
      Message.new!(:user, "Responde una ayuda breve sin productos conectados.")
    ]
  end

  defp native_tool_request(model_id) do
    Request.new!(probe_scope(), %{
      session_public_id: "chat_sess_openrouter_model_validation_tool",
      model: model_id,
      messages: [
        Message.new!(:system, PromptBuilder.tool_orchestrator_prompt()),
        Message.new!(:user, "Busca un producto disponible para una validacion breve.")
      ],
      max_output_tokens: 640,
      metadata: %{
        "workflow_phase" => "tool_orchestrator",
        "reasoning" => false
      }
    })
  end

  defp response_format(:planner), do: PlannerDecision.response_format()
  defp response_format(:evidence_review), do: PlannerDecision.response_format()
  defp response_format(:final_answer), do: RecommendationPresentation.response_format()

  defp workflow_phase(:planner), do: "planner"
  defp workflow_phase(:evidence_review), do: "planner"
  defp workflow_phase(:final_answer), do: "final_answer"

  defp planner_stage_for_phase(:planner), do: "initial_plan"
  defp planner_stage_for_phase(:evidence_review), do: "evidence_review"
  defp planner_stage_for_phase(_phase), do: nil

  defp strict_schema_llm_opts(state, opts) do
    common_llm_opts(state, opts)
    |> Keyword.put(:tools_enabled, false)
    |> Keyword.put(:structured_outputs, true)
    |> Keyword.put(:openrouter_response_healing, true)
    |> Keyword.put(:response_healing, true)
  end

  defp native_tool_llm_opts(state, opts) do
    common_llm_opts(state, opts)
    |> Keyword.put(:tools_enabled, true)
    |> Keyword.put(:tool_choice, "auto")
    |> Keyword.put(:reasoning, false)
  end

  defp workflow_llm_opts(state, opts) do
    common_llm_opts(state, opts)
    |> Keyword.put(:native_tool_orchestration, validation_workflow_native_tools?(opts))
    |> Keyword.put(:structured_outputs, true)
    |> Keyword.put(:max_native_tool_rounds, 3)
    |> Keyword.put(:llm_response_retry_budget, 0)
    |> Keyword.put(:provider_pacing, Keyword.get(opts, :provider_pacing, true))
    |> Keyword.put(:live_qa, true)
    |> Keyword.put(:live_qa_daily_attempt_limit, validation_max_live_attempts(opts))
    |> maybe_put(:skip_budget, Keyword.get(opts, :skip_budget))
  end

  defp common_llm_opts(state, opts) do
    [
      provider: :openrouter,
      model: state.model_id,
      models: [state.model_id],
      provider_policy: hard_rule_policy(state.model_id, state.compatible_provider_slugs, opts),
      skip_model_catalog_validation: true
    ]
    |> maybe_put(:provider_module, Keyword.get(opts, :provider_module))
    |> maybe_put(:base_url, Keyword.get(opts, :base_url))
    |> maybe_put(:api_key, Keyword.get(opts, :api_key))
  end

  defp hard_rule_policy(model_id, compatible_provider_slugs, opts) do
    profile = Keyword.get(opts, :provider_profile, "weighted")

    LiveOpenRouter.paid_provider_policy(model_id, provider_profile: profile)
    |> Map.put(:require_parameters, true)
    |> Map.put(:data_collection, "deny")
    |> Map.put(:allow_fallbacks, true)
    |> maybe_constrain_degraded_weighted_policy(compatible_provider_slugs)
  end

  defp maybe_constrain_degraded_weighted_policy(policy, compatible_provider_slugs) do
    slugs =
      compatible_provider_slugs
      |> List.wrap()
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.uniq()

    cond do
      Map.has_key?(policy, :only) ->
        policy

      policy[:degraded_from_profile] == "weighted" and slugs != [] ->
        policy
        |> Map.put(:order, slugs)
        |> Map.put(:only, slugs)

      true ->
        policy
    end
  end

  defp ensure_strict_schema_body(body) do
    cond do
      get_in(body, ["response_format", "type"]) != "json_schema" ->
        {:error, :missing_response_format}

      get_in(body, ["response_format", "json_schema", "strict"]) != true ->
        {:error, :missing_strict_schema}

      body["structured_outputs"] != true ->
        {:error, :missing_structured_outputs}

      provider_require_parameters?(body["provider"]) != true ->
        {:error, :missing_provider_require_parameters}

      not response_healing_plugin_enabled?(body["plugins"]) ->
        {:error, :missing_response_healing}

      true ->
        :ok
    end
  end

  defp ensure_native_tool_body(body) do
    cond do
      not (is_list(body["tools"]) and body["tools"] != []) ->
        {:error, :missing_tools}

      body["tool_choice"] != "auto" ->
        {:error, :missing_auto_tool_choice}

      provider_require_parameters?(body["provider"]) != true ->
        {:error, :missing_provider_require_parameters}

      true ->
        :ok
    end
  end

  defp response_healing_plugin_enabled?(plugins) when is_list(plugins) do
    response_healing_plugin_id = Plugins.response_healing_plugin_id()

    Enum.any?(plugins, fn
      %{"id" => ^response_healing_plugin_id, "enabled" => false} -> false
      %{"id" => ^response_healing_plugin_id} -> true
      _plugin -> false
    end)
  end

  defp response_healing_plugin_enabled?(_plugins), do: false

  defp provider_require_parameters?(provider_policy) when is_map(provider_policy) do
    Map.get(provider_policy, :require_parameters) ||
      Map.get(provider_policy, "require_parameters") ||
      false
  end

  defp provider_require_parameters?(_provider_policy), do: false

  defp validate_structured_response(%Response{} = response, :planner) do
    case PlannerDecision.from_response(response,
           planner_stage: "initial_plan",
           allowed_next_actions: ["answer_now", "needs_clarification", "tool_assessment"],
           allow_initial_final_answer?: true
         ) do
      {:ok, _decision} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp validate_structured_response(%Response{} = response, :evidence_review) do
    case PlannerDecision.from_response(response,
           planner_stage: "evidence_review",
           allowed_next_actions: ["final_answer", "needs_clarification", "tool_assessment"]
         ) do
      {:ok, _decision} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp validate_structured_response(%Response{} = response, :final_answer) do
    case RecommendationPresentation.normalize_response(response, nil) do
      {:ok, _response, _presentation} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp ensure_tool_call(%Response{tool_calls: [_tool_call | _rest]}), do: :ok
  defp ensure_tool_call(%Response{}), do: {:error, :missing_tool_call}

  defp ensure_selected_provider_compatible(%Response{} = response, compatible_provider_slugs) do
    case selected_provider_slug(response.metadata) do
      nil ->
        :ok

      provider_slug ->
        if provider_slug in compatible_provider_slugs do
          :ok
        else
          {:error, :selected_provider_not_compatible}
        end
    end
  end

  defp validation_scope(opts) do
    cond do
      match?(%Scope{}, Keyword.get(opts, :validation_scope)) ->
        {:ok, Keyword.fetch!(opts, :validation_scope)}

      match?(%Scope{}, Keyword.get(opts, :scope)) ->
        {:ok, Keyword.fetch!(opts, :scope)}

      tenant_public_id = validation_tenant_public_id(opts) ->
        with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id) do
          Tenants.ensure_active_scope(scope)
        end

      true ->
        {:error, :missing_validation_tenant_public_id}
    end
  end

  defp validation_session(%Scope{} = scope) do
    Chat.start_session(scope, %{
      origin: "https://validation.agentic-assistant-platform.local",
      metadata: %{"purpose" => "openrouter_model_validation"}
    })
  end

  defp run_validation_workflow(%Scope{} = scope, session, state, opts) do
    Chat.respond_to_user_message(scope, session.public_id, validation_workflow_prompt(opts),
      workflow_contract: "planned_tool_answer",
      model: state.model_id,
      llm_opts: workflow_llm_opts(state, opts),
      rag_opts: Keyword.get(opts, :rag_opts, [])
    )
  end

  defp ensure_workflow_report(report, model_id, opts) do
    phases = Map.keys(report.summary.workflow_phases)
    required_phases = required_workflow_phases(opts)
    planner_stages = Map.keys(report.summary.planner_stages)
    required_planner_stages = required_workflow_planner_stages(opts)

    cond do
      not Enum.all?(required_phases, &(&1 in phases)) ->
        {:error, :workflow_missing_required_phases}

      not Enum.all?(required_planner_stages, &(&1 in planner_stages)) ->
        {:error, :workflow_missing_required_planner_stage}

      report.summary.hidden_model_fallback_count != 0 ->
        {:error, :workflow_hidden_model_fallback}

      Enum.any?(report.attempts, &(&1.provider != "openrouter")) ->
        {:error, :workflow_non_openrouter_provider}

      Enum.any?(report.attempts, &(not workflow_attempt_model_matches?(&1, model_id))) ->
        {:error, :workflow_wrong_model}

      Enum.any?(report.attempts, &(&1.provider_require_parameters != true)) ->
        {:error, :workflow_missing_provider_require_parameters}

      Enum.any?(report.attempts, &(&1.contract_failure == "native_tool_loop_exhausted")) ->
        {:error, :workflow_native_tool_loop_exhausted}

      true ->
        :ok
    end
  end

  defp workflow_attempt_model_matches?(attempt, model_id) do
    workflow_attempt_requested_model_matches?(attempt, model_id) and
      model_id_matches?(Map.get(attempt, :response_model), model_id)
  end

  defp workflow_attempt_requested_model_matches?(attempt, model_id) do
    expected_route_id = OpenRouterModel.route_id(model_id)
    route_id = Map.get(attempt, :route_id)

    cond do
      route_id == expected_route_id ->
        true

      route_id in [nil, ""] ->
        model_id_matches?(Map.get(attempt, :requested_model), model_id)

      true ->
        false
    end
  end

  defp model_id_matches?(requested_model, model_id)
       when is_binary(requested_model) and is_binary(model_id) do
    requested_model = String.replace_prefix(requested_model, "openrouter/", "")

    requested_model == model_id or String.starts_with?(requested_model, model_id <> "-")
  end

  defp model_id_matches?(_requested_model, _model_id), do: false

  defp required_workflow_phases(opts) do
    if validation_workflow_native_tools?(opts) do
      ["planner", "tool_orchestrator", "final_answer"]
    else
      ["planner", "final_answer"]
    end
  end

  defp required_workflow_planner_stages(opts) do
    if validation_workflow_native_tools?(opts) do
      ["initial_plan", "evidence_review"]
    else
      ["initial_plan"]
    end
  end

  defp run_injected_gate(state, step, fun) do
    case fun.() do
      {:ok, summary} when is_map(summary) ->
        {:ok,
         put_step(state, step, Map.put(summary, "status", Map.get(summary, "status", "passed")))}

      :ok ->
        {:ok, put_step(state, step, %{"status" => "passed"})}

      {:error, failure} when is_map(failure) ->
        {:error, Map.put_new(failure, :step_summaries, state.step_summaries)}

      {:error, reason} ->
        {:error, fail_step(state, step, "#{step}_failed", inspect(reason))}
    end
  end

  defp put_step(state, step, summary) do
    summary =
      summary
      |> Map.new(fn {key, value} -> {to_string(key), safe_metadata_value(value)} end)

    Map.update!(state, :step_summaries, &Map.put(&1, step, summary))
  end

  defp fail_step(state, step, code, message, metadata \\ %{}) do
    summary =
      %{"status" => "failed", "failure_code" => safe_code(code)}
      |> Map.merge(metadata)

    failure(
      code,
      message,
      step,
      put_step(state, step, summary).step_summaries,
      metadata
    )
    |> Map.put(:chat_session_id, state.chat_session_id)
  end

  defp selected_provider_label(metadata) when is_map(metadata) do
    metadata
    |> selected_provider()
    |> case do
      %{} = provider ->
        [provider["provider_name"], provider["endpoint_id"], provider["status"]]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join("/")
        |> case do
          "" -> nil
          value -> value
        end

      _provider ->
        nil
    end
  end

  defp selected_provider_label(_metadata), do: nil

  defp selected_provider_slug(metadata) when is_map(metadata) do
    metadata
    |> selected_provider()
    |> case do
      %{} = provider ->
        provider["provider_slug"] || provider["slug"] || slugify(provider["provider_name"])

      _provider ->
        nil
    end
  end

  defp selected_provider_slug(_metadata), do: nil

  defp selected_provider(metadata) when is_map(metadata) do
    metadata
    |> get_in(["openrouter", "providers"])
    |> case do
      providers when is_list(providers) ->
        Enum.find(providers, &successful_provider?/1) || List.first(providers)

      _providers ->
        nil
    end
  end

  defp successful_provider?(%{"status" => status}) when is_integer(status),
    do: status >= 200 and status < 300

  defp successful_provider?(%{"status" => status}) when is_binary(status) do
    case Integer.parse(status) do
      {status, ""} -> status >= 200 and status < 300
      _status -> false
    end
  end

  defp successful_provider?(_provider), do: false

  defp metadata_opts(opts) do
    Keyword.take(opts, [:base_url, :api_key, :receive_timeout, :timeout])
  end

  defp validation_config do
    Application.get_env(:agentic_assistant_platform_ve, :openrouter_model_validation, [])
  end

  defp validation_tenant_public_id(opts) do
    Keyword.get(opts, :validation_tenant_public_id) ||
      Keyword.get(validation_config(), :tenant_public_id)
  end

  defp validation_max_live_attempts(opts) do
    Keyword.get(opts, :max_live_attempts) ||
      Keyword.get(validation_config(), :max_live_attempts, 5)
  end

  defp validation_workflow_native_tools?(opts) do
    case Keyword.fetch(opts, :workflow_native_tool_orchestration) do
      {:ok, value} ->
        value == true

      :error ->
        Keyword.get(validation_config(), :workflow_native_tool_orchestration, false) == true
    end
  end

  defp validation_workflow_prompt(opts) do
    Keyword.get(opts, :workflow_prompt) ||
      Keyword.get(
        validation_config(),
        :workflow_prompt,
        "Busco un producto disponible para validar el flujo completo."
      )
  end

  defp strict_step_name(:planner), do: @planner_step
  defp strict_step_name(:evidence_review), do: @evidence_review_step
  defp strict_step_name(:final_answer), do: @final_step

  defp probe_scope do
    %Scope{
      tenant_id: 0,
      tenant_public_id: "ten_openrouter_model_validation",
      status: "active",
      tier: "internal"
    }
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, ""), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp safe_code(code) do
    code
    |> to_string()
    |> String.replace(~r/[^a-z0-9_:-]+/i, "_")
    |> String.slice(0, 120)
  end

  defp safe_metadata_value(value) when is_binary(value), do: Error.sanitize_message(value)
  defp safe_metadata_value(value) when is_integer(value) or is_float(value), do: value
  defp safe_metadata_value(value) when is_boolean(value) or is_nil(value), do: value
  defp safe_metadata_value(value) when is_list(value), do: Enum.map(value, &safe_metadata_value/1)

  defp safe_metadata_value(value) when is_map(value) do
    Map.new(value, fn {key, map_value} -> {to_string(key), safe_metadata_value(map_value)} end)
  end

  defp safe_metadata_value(value), do: value |> inspect() |> Error.sanitize_message()

  defp slugify(value) when is_binary(value) and value != "" do
    value
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  defp slugify(_value), do: nil
end
