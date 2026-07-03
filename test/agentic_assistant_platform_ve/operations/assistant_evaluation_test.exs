defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluationTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.AttemptRuntimeDiagnostics
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Corpus
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Report
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Scoring
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants

  setup :restore_runtime_adoption_config

  defmodule TenantRouteProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      if pid = Process.get(:assistant_evaluation_test_pid) do
        send(
          pid,
          {:tenant_route_provider_call, request.metadata["workflow_phase"], request.model}
        )
      end

      if Process.get(:assistant_evaluation_timeout_first_route?) == true and
           request.model == "google/gemma-4-26b-a4b-it" do
        {:error, Error.timeout("Provider timed out", %{"transport_reason" => "recv_timeout"})}
      else
        content =
          case request.metadata["workflow_phase"] do
            "planner" -> planner_content()
            "final_answer" -> final_answer_content()
          end

        {:ok,
         %Response{
           content: content,
           provider: "openrouter",
           model: request.model,
           latency_ms: 5,
           usage:
             Usage.new(%{
               input_tokens: 7,
               output_tokens: 5,
               provider_actual_cost_micros: 3
             })
         }}
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}

    defp planner_content do
      Jason.encode!(%{
        "turn_action" => "final_answer",
        "catalog_intent" => "other",
        "normalized_query" => "saludo",
        "current_intent" => "saludo",
        "follow_up_reference" => "",
        "context_layers_used" => [],
        "answer_text" => "",
        "tool_objective" => "",
        "evidence_gap" => "none",
        "planner_stage_echo" => "initial_plan",
        "tool_activity_text" => "",
        "evidence_judgement" => "not_applicable",
        "query_revision" => %{"reason" => "none", "revised_query" => ""},
        "evidence_fit_reason" => ""
      })
    end

    defp final_answer_content do
      Jason.encode!(%{
        "answer_text" => "Hola, puedo ayudarte a buscar productos del catalogo.",
        "card_mode" => "none",
        "selected_products" => []
      })
    end
  end

  test "default matrix compares multi-turn prompts with a bounded worst-case ceiling" do
    matrix = AssistantEvaluation.matrix()

    assert length(matrix) == 3
    assert AssistantEvaluation.max_provider_requests(matrix) == 42
    assert Enum.all?(matrix, &(&1.prompt_count == 2))

    assert Enum.uniq(Enum.map(matrix, & &1.prompt_family)) == [
             "discovery",
             "comparison",
             "fallback"
           ]

    assert Enum.uniq(Enum.map(matrix, & &1.behavior_mode)) == ["planned_tool_answer"]
  end

  test "dry_run returns only safe evaluation planning metadata" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.planned_cases == 3
    assert summary.max_provider_requests == 42
    assert summary.remaining_daily_attempts_after_max == 8
    assert summary.prompt_budget_modes == ["8k"]
    assert summary.token_budget == 420_000
    assert summary.rpm_limit == 5
    assert summary.runner == "widget_turn"
    refute Map.has_key?(summary, :prompts)
  end

  test "dry_run ignores legacy direct runner options" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 50,
               runner: :direct
             )

    assert summary.runner == "widget_turn"
  end

  test "run uses the widget-turn path by default" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)

    prompt_family = %{
      id: "widget_path_smoke",
      prompt: "Hola",
      turns: ["Hola"]
    }

    behavior_mode = %{
      id: "widget_planned",
      workflow_contract: "planned_tool_answer",
      assistant_profile: :none
    }

    assert {:ok, [result]} =
             AssistantEvaluation.run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 20,
               llm_opts: [provider: :fake, route_ids: []],
               prompt_families: [prompt_family],
               behavior_modes: [behavior_mode],
               models: ["openrouter/openai/gpt-oss-120b"]
             )

    assert result.status == "succeeded"
    assert result.provider_requests == 1

    assert 1 ==
             Repo.aggregate(
               from(turn in Turn, where: turn.tenant_id == ^scope.tenant_id),
               :count
             )
  end

  test "run can use tenant widget route order instead of a pinned model" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)

    widget_settings_fixture(scope,
      live_llm_routes: [
        "openrouter/google/gemma-4-26b-a4b-it",
        "openrouter/openai/gpt-oss-120b"
      ],
      llm_response_retry_budget: 0
    )

    prompt_family = %{
      id: "tenant_route_order",
      prompt: "Hola",
      turns: ["Hola"]
    }

    behavior_mode = %{
      id: "widget_planned",
      workflow_contract: "planned_tool_answer",
      assistant_profile: :none
    }

    Process.put(:assistant_evaluation_test_pid, self())

    assert {:ok, [result]} =
             AssistantEvaluation.run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 20,
               tenant_routes: true,
               tenant_route_limit: 1,
               llm_opts: [
                 provider_module: TenantRouteProvider,
                 skip_budget: true,
                 provider_pacing: false
               ],
               prompt_families: [prompt_family],
               behavior_modes: [behavior_mode],
               models: ["openrouter/openai/gpt-oss-120b"]
             )

    assert result.status == "succeeded"
    assert result.provider_requests == 2

    assert_receive {:tenant_route_provider_call, "planner", "google/gemma-4-26b-a4b-it"}
    assert_receive {:tenant_route_provider_call, "final_answer", "google/gemma-4-26b-a4b-it"}

    assert result.route_diagnostics.totals.attempts == 2
    assert [route] = result.route_diagnostics.routes
    assert route.route_id == "openrouter/google/gemma-4-26b-a4b-it"
    assert route.route_index == 1
    assert route.route_count == 1
    assert route.succeeded == 2
    assert route.failed == 0
    assert route.provider_actual_cost_micros == 6
  after
    Process.delete(:assistant_evaluation_test_pid)
  end

  test "run reports route diagnostics when tenant route order falls back" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)

    widget_settings_fixture(scope,
      live_llm_routes: [
        "openrouter/google/gemma-4-26b-a4b-it",
        "openrouter/openai/gpt-oss-120b"
      ],
      llm_response_retry_budget: 0
    )

    prompt_family = %{
      id: "tenant_route_fallback",
      prompt: "Hola",
      turns: ["Hola"]
    }

    behavior_mode = %{
      id: "widget_planned",
      workflow_contract: "planned_tool_answer",
      assistant_profile: :none
    }

    Process.put(:assistant_evaluation_test_pid, self())
    Process.put(:assistant_evaluation_timeout_first_route?, true)

    assert {:ok, [result]} =
             AssistantEvaluation.run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 20,
               tenant_routes: true,
               tenant_route_limit: 2,
               llm_opts: [
                 provider_module: TenantRouteProvider,
                 skip_budget: true,
                 provider_pacing: false
               ],
               prompt_families: [prompt_family],
               behavior_modes: [behavior_mode],
               models: ["openrouter/openai/gpt-oss-120b"]
             )

    assert result.status == "succeeded"
    assert result.provider_requests == 4

    assert [
             %{
               route_id: "openrouter/google/gemma-4-26b-a4b-it",
               route_index: 1,
               route_count: 2,
               attempts: 2,
               succeeded: 0,
               failed: 2,
               timeout_count: 2,
               fallback_count: 0,
               fallback_reasons: ["timeout"]
             },
             %{
               route_id: "openrouter/openai/gpt-oss-120b",
               route_index: 2,
               route_count: 2,
               attempts: 2,
               succeeded: 2,
               failed: 0,
               timeout_count: 0,
               fallback_count: 2,
               fallback_reasons: ["timeout"],
               provider_actual_cost_micros: 6
             }
           ] = result.route_diagnostics.routes

    assert result.route_diagnostics.totals.attempts == 4
    assert result.route_diagnostics.totals.timeout_count == 2
    assert result.route_diagnostics.totals.fallback_count == 2
    assert result.route_diagnostics.totals.provider_actual_cost_micros == 6

    assert result.attempt_runtime_diagnostics.totals.attempts == 4
    assert result.attempt_runtime_diagnostics.totals.ordered_route_fallback_attempts == 2
    assert result.attempt_runtime_diagnostics.totals.ordered_route_fallback_decisions == 2
    assert result.attempt_runtime_diagnostics.totals.strict_response_format_attempts == 4
  after
    Process.delete(:assistant_evaluation_test_pid)
    Process.delete(:assistant_evaluation_timeout_first_route?)
  end

  test "compaction_dry_run plans one long linked chat per budget mode" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.compaction_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50,
               prompt_budget_modes: ["8k", "16k"]
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_compaction"
    assert summary.planned_cases == 2
    assert summary.planned_chat_sessions == 2
    assert summary.max_provider_requests == 28
    assert summary.remaining_daily_attempts_after_max == 22
    assert summary.prompt_budget_modes == ["8k", "16k"]

    assert [%{prompt_budget_mode: "8k"} = eight_k, %{prompt_budget_mode: "16k"} = sixteen_k] =
             summary.cases

    assert eight_k.planned_chat_sessions == 1
    assert eight_k.seed_message_count > 4
    assert eight_k.seed_token_estimate >= eight_k.session_compaction_min_tokens
    assert eight_k.max_provider_requests == 14

    assert sixteen_k.planned_chat_sessions == 1
    assert sixteen_k.seed_message_count > eight_k.seed_message_count
    assert sixteen_k.seed_token_estimate >= sixteen_k.session_compaction_min_tokens

    refute inspect(summary) =~ "Sigo con el mismo caso"
    refute inspect(summary) =~ "Contexto largo"
  end

  test "context_smoke_dry_run plans one cheap linked chat with bounded recall enabled" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.context_smoke_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_context_smoke"
    assert summary.planned_cases == 1
    assert summary.planned_chat_sessions == 1
    assert summary.max_provider_requests == 21
    assert summary.remaining_daily_attempts_after_max == 29
    assert summary.prompt_budget_modes == ["8k"]

    assert [%{prompt_budget_mode: "8k"} = smoke] = summary.cases
    assert smoke.planned_chat_sessions == 1
    assert smoke.live_turns == 3
    assert smoke.seed_message_count > 2
    assert smoke.seed_token_estimate >= smoke.session_compaction_min_tokens
    assert smoke.context_recall[:enabled]

    refute inspect(summary) =~ "Volviendo a la poceta"
    refute inspect(summary) =~ "Estoy arreglando mi casa"
  end

  test "tool_smoke_dry_run plans one linked chat that stresses deterministic tools" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.tool_smoke_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "single_session_tool_smoke"
    assert summary.planned_cases == 1
    assert summary.planned_chat_sessions == 1
    assert summary.max_provider_requests == 42
    assert summary.remaining_daily_attempts_after_max == 8
    assert summary.prompt_budget_modes == ["8k"]

    assert [%{prompt_budget_mode: "8k"} = smoke] = summary.cases
    assert smoke.planned_chat_sessions == 1
    assert smoke.live_turns == 6
    assert smoke.seed_message_count == 0
    assert smoke.seed_token_estimate == 0
    refute smoke.context_recall[:enabled]

    refute inspect(summary) =~ "poceta esta negra"
    refute inspect(summary) =~ "filtracion del techo"
  end

  test "tool_smoke_dry_run can budget tenant widget route order explicitly" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    widget_settings_fixture(scope,
      live_llm_routes: [
        "openrouter/google/gemma-4-26b-a4b-it",
        "openrouter/openai/gpt-oss-120b",
        "openrouter/openai/gpt-oss-20b"
      ],
      llm_response_retry_budget: 1
    )

    assert {:ok, summary} =
             AssistantEvaluation.tool_smoke_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               daily_attempt_limit: 200,
               tenant_routes: true,
               tenant_route_limit: 2
             )

    assert summary.route_mode == "tenant_live_llm_routes"

    assert summary.route_ids == [
             "openrouter/google/gemma-4-26b-a4b-it",
             "openrouter/openai/gpt-oss-120b"
           ]

    assert summary.tenant_route_limit == 2
    assert summary.provider_request_route_multiplier == 4
    assert summary.max_provider_requests == 168
    assert summary.remaining_daily_attempts_after_max == 32
  end

  test "corpus_dry_run plans paired corpus tracks with safe staging baseline metadata" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.corpus_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               corpus: ["general_store_baseline_v1", "hardware_store_niche_probe_v1"],
               daily_attempt_limit: 100
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "corpus"
    assert summary.planned_cases == 8
    assert summary.planned_chat_sessions == 8
    assert summary.max_provider_requests == 77
    assert summary.remaining_daily_attempts_after_max == 23
    assert summary.corpus_tracks == ["general_store_baseline", "hardware_store_niche_probe"]
    assert summary.staging_baseline.tenant_public_id == scope.tenant_public_id
    assert summary.staging_baseline.widget_runtime.workflow_contract == "planned_tool_answer"

    assert Enum.all?(summary.cases, &Map.has_key?(&1, :expectations))
    refute inspect(summary) =~ "Compara las opciones disponibles"
    refute inspect(summary) =~ "poceta que bota"
    refute inspect(summary) =~ "manchas oscuras de sarro"
  end

  test "corpus_dry_run supports long-chat seed dialogue and workflow comparison safely" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:ok, summary} =
             AssistantEvaluation.corpus_dry_run(
               scope.tenant_public_id,
               "https://store.example.com",
               corpus: ["general_store_long_chat_service_v1"],
               workflow_contracts: ["direct_answer", "planned_tool_answer"],
               daily_attempt_limit: 50
             )

    assert summary.dry_run
    assert summary.evaluation_kind == "corpus"
    assert summary.planned_cases == 1
    assert summary.max_provider_requests == 15
    assert summary.corpus_tracks == ["general_store_long_chat_service"]

    assert Enum.map(summary.cases, & &1.workflow_contract) == ["planned_tool_answer"]
    assert Enum.all?(summary.cases, &(&1.expertise_mode == "general_store"))
    assert Enum.all?(summary.cases, &(&1.force_compaction == true))
    assert Enum.all?(summary.cases, &(&1.seed_message_count > 0))
    assert Enum.all?(summary.cases, &(&1.seed_token_estimate > 0))

    refute inspect(summary) =~ "Estoy armando una compra grande"
    refute inspect(summary) =~ "telefono de la persona mayor"
  end

  test "corpus parser rejects transcript-like unsafe fields" do
    assert {:error, {:unsafe_corpus_field, ["scenarios", "raw_transcript"]}} =
             Corpus.from_map(%{
               "id" => "unsafe",
               "track" => "general_store_baseline",
               "default_behavior" => %{},
               "scenarios" => [
                 %{
                   "id" => "bad",
                   "turns" => ["Hola"],
                   "raw_transcript" => "do not store this"
                 }
               ]
             })
  end

  test "corpus parser accepts bounded purpose-written seed dialogue" do
    assert {:ok, corpus} =
             Corpus.from_map(%{
               "id" => "seeded",
               "track" => "general_store_long_chat_service",
               "default_behavior" => %{
                 "workflow_contract" => "planned_tool_answer",
                 "assistant_profile" => "general_store"
               },
               "scenarios" => [
                 %{
                   "id" => "seeded-case",
                   "seed_dialogue" => [
                     %{"role" => "user", "content" => "Busco mercado familiar."},
                     %{"role" => "assistant", "content" => "Puedo ayudarte por categoria."}
                   ],
                   "turns" => ["Ahora compara por mejor valor."],
                   "force_compaction" => true
                 }
               ]
             })

    [evaluation_case] = Corpus.to_cases(corpus, workflow_contracts: ["direct_answer"])

    assert evaluation_case.workflow_contract == "planned_tool_answer"
    assert evaluation_case.assistant_profile == :general_store
    assert evaluation_case.force_compaction
    assert evaluation_case.seed_message_count == 2
    assert evaluation_case.max_case_provider_requests == 8
  end

  test "scoring flags identifier leakage and missing price comparison separately" do
    evaluation_case = %{
      expectations: %{
        "catalog_fit" => "expected",
        "selected_cards" => "optional",
        "forbidden_visible_identifiers" => ["external_id", "sku", "citation_key"],
        "price_comparison" => %{"required" => true}
      }
    }

    audit = %{
      transcript: [
        %{
          role: "assistant",
          metadata: %{"grounding" => %{"citations" => [%{"title" => "Producto A"}]}}
        }
      ],
      retrieval_traces: [
        %{id: "rag_trace_1", items: [%{"external_id" => "prod_internal_1"}]}
      ],
      context_manifests: []
    }

    score =
      Scoring.score_case(
        evaluation_case,
        "Te recomiendo el external_id prod_internal_1 porque es economico.",
        [],
        audit
      )

    assert score.dimensions["identifier_leakage"] == "fail"
    assert score.dimensions["price_comparison_correctness"] == "fail_missing"
    assert "identifier_leakage" in score.failure_labels
    assert "price_comparison_missing" in score.failure_labels
  end

  test "attempt runtime diagnostics group strict, tool, retry, fallback, and memory attempts safely" do
    diagnostics =
      AttemptRuntimeDiagnostics.build([
        %Attempt{
          id: 1,
          status: "failed",
          provider: "openrouter",
          model: "deepseek/deepseek-v4-flash",
          metadata: %{
            "attempt_plan_version" => 1,
            "workflow_phase" => "planner",
            "response_format_sent" => true,
            "structured_output_strict" => true,
            "retry_policy" => "structured_contract_retry",
            "contract_failure" => "invalid_json",
            "failure_category" => "invalid_structured_output",
            "raw_provider_response" => "must not leak"
          }
        },
        %Attempt{
          id: 2,
          status: "succeeded",
          provider: "openrouter",
          model: "openai/gpt-oss-120b",
          metadata: %{
            "attempt_plan_version" => 1,
            "workflow_phase" => "final_answer",
            "route_id" => "openrouter/openai/gpt-oss-120b",
            "response_format_sent" => true,
            "structured_output_strict" => true,
            "retry_policy" => "ordered_route_fallback"
          }
        },
        %Attempt{
          id: 3,
          status: "succeeded",
          provider: "openrouter",
          model: "minimax/minimax-m2.7",
          metadata: %{
            "workflow_phase" => "tool_orchestrator",
            "tools_sent" => true,
            "tools_enabled" => true,
            "prompt" => "must not leak"
          }
        },
        %ReasoningAttempt{
          id: 4,
          attempt_type: "memory_validation",
          status: "failed",
          provider: "openrouter",
          model: "openai/gpt-oss-120b",
          metadata: %{
            "attempt_plan_version" => 1,
            "response_format_sent" => true,
            "structured_output_strict" => true,
            "retry_policy" => "structured_contract_retry",
            "response_retry_decision" => "route_retry",
            "contract_failure" => "invalid_shape",
            "raw_response" => "must not leak"
          }
        }
      ])

    assert diagnostics.totals.attempts == 4
    assert diagnostics.totals.chat_attempts == 3
    assert diagnostics.totals.agent_memory_attempts == 1
    assert diagnostics.totals.strict_chat_attempts == 2
    assert diagnostics.totals.strict_chat_attempt_runtime_attempts == 2
    assert diagnostics.totals.strict_chat_attempt_runtime_complete
    assert diagnostics.totals.strict_response_format_attempts == 3
    assert diagnostics.totals.tool_call_attempts == 1
    assert diagnostics.totals.same_route_retry_attempts == 2
    assert diagnostics.totals.same_route_retry_decisions == 1
    assert diagnostics.totals.ordered_route_fallback_attempts == 1
    assert diagnostics.totals.ordered_route_fallback_decisions == 0
    assert diagnostics.totals.contract_failure_attempts == 2

    assert %{
             source: "agent_memory",
             attempt_type: "memory_validation",
             execution_mode: "strict_response_format",
             response_retry_decision: "route_retry"
           } = Enum.find(diagnostics.rows, &(&1.source == "agent_memory"))

    assert %{
             source: "chat",
             workflow_phase: "tool_orchestrator",
             execution_mode: "tool_call"
           } = Enum.find(diagnostics.rows, &(&1.workflow_phase == "tool_orchestrator"))

    refute inspect(diagnostics) =~ "must not leak"
    refute inspect(diagnostics) =~ "raw_response"
    refute inspect(diagnostics) =~ "prompt"
  end

  test "reports aggregate safe attempt runtime diagnostics" do
    diagnostics =
      AttemptRuntimeDiagnostics.build([
        %Attempt{
          id: 10,
          status: "failed",
          provider: "openrouter",
          model: "deepseek/deepseek-v4-flash",
          metadata: %{
            "attempt_plan_version" => 1,
            "workflow_phase" => "planner",
            "response_format_sent" => true,
            "retry_policy" => "structured_contract_retry",
            "contract_failure" => "invalid_json",
            "provider_response_body" => "must not leak"
          }
        },
        %ReasoningAttempt{
          id: 11,
          attempt_type: "memory_derivation",
          status: "succeeded",
          provider: "openrouter",
          model: "openai/gpt-oss-120b",
          metadata: %{
            "attempt_plan_version" => 1,
            "response_format_sent" => true,
            "retry_policy" => "ordered_route_fallback",
            "route_id" => "openrouter/openai/gpt-oss-120b"
          }
        }
      ])

    prepared = %{
      evaluation_kind: "corpus",
      tenant_public_id: "tenant_public_test",
      origin: "https://store.example.com",
      corpora: [],
      cases: [%{id: "case-1"}],
      max_provider_requests: 2,
      rpm_limit: 30,
      opts: [widget_qa_status: :passed]
    }

    result = %{
      case_id: "case-1",
      corpus_id: "corpus-1",
      corpus_track: "general_store_baseline",
      scenario_id: "scenario-1",
      labels: [],
      status: "succeeded",
      session_id: "chat_sess_test",
      turn_ids: ["chat_turn_test"],
      workflow_contract: "planned_tool_answer",
      expertise_mode: "general_store",
      model: "openrouter/test",
      provider_requests: 2,
      attempt_ids: [10, 11],
      duration_ms: 15,
      usage: %{input_tokens: 10, output_tokens: 4},
      route_diagnostics: %{
        routes: [
          %{
            route_index: 1,
            route_count: 2,
            route_id: "openrouter/deepseek/deepseek-v4-flash",
            attempts: 1,
            succeeded: 0,
            failed: 1,
            timeout_count: 0,
            invalid_response_count: 1,
            fallback_count: 0,
            structured_retry_count: 1,
            input_tokens: 10,
            output_tokens: 0,
            estimated_cost_micros: 9,
            provider_actual_cost_micros: 7,
            failure_types: ["invalid_response"],
            fallback_reasons: []
          }
        ],
        totals: %{
          route_count: 1,
          attempts: 1,
          succeeded: 0,
          failed: 1,
          timeout_count: 0,
          invalid_response_count: 1,
          fallback_count: 0,
          structured_retry_count: 1,
          input_tokens: 10,
          output_tokens: 0,
          estimated_cost_micros: 9,
          provider_actual_cost_micros: 7
        }
      },
      attempt_runtime_diagnostics: diagnostics,
      failure_labels: [],
      scoring: %{dimensions: %{}, evidence: %{}}
    }

    report = Report.build(prepared, [result])

    assert report.attempt_runtime_review.totals.attempts == 2
    assert report.attempt_runtime_review.totals.chat_attempts == 1
    assert report.attempt_runtime_review.totals.agent_memory_attempts == 1
    assert report.attempt_runtime_review.totals.strict_chat_attempts == 1
    assert report.attempt_runtime_review.totals.strict_chat_attempt_runtime_attempts == 1
    assert report.attempt_runtime_review.totals.same_route_retry_attempts == 1
    assert report.attempt_runtime_review.totals.ordered_route_fallback_attempts == 1
    assert report.attempt_runtime_review.totals.same_route_retry_decisions == 0
    assert report.attempt_runtime_review.totals.ordered_route_fallback_decisions == 0
    assert report.attempt_runtime_review.retry_policies["structured_contract_retry"] == 1
    assert report.attempt_runtime_review.retry_policies["ordered_route_fallback"] == 1
    assert report.attempt_runtime_review.contract_failures["invalid_json"] == 1
    assert report.usage.estimated_cost_micros == 9
    assert report.usage.provider_actual_cost_micros == 7
    assert report.phase_50_review.attempt_runtime.strict_chat_runtime_status == "passed"
    assert report.phase_50_review.attempt_runtime.strict_response_format_attempts == 2
    assert report.phase_50_review.attempt_runtime.tool_call_attempts == 0
    assert report.phase_50_review.token_cost.estimated_cost_micros == 9
    assert report.phase_50_review.token_cost.provider_actual_cost_micros == 7
    assert report.phase_50_review.widget_qa.status == "passed"

    assert [case_result] = report.cases
    assert case_result.attempt_runtime_diagnostics.totals.agent_memory_attempts == 1
    assert case_result.route_diagnostics.totals.structured_retry_count == 1

    assert [%{route_id: "openrouter/deepseek/deepseek-v4-flash"}] =
             case_result.route_diagnostics.routes

    refute inspect(report) =~ "must not leak"
    refute inspect(report) =~ "provider_response_body"
  end

  test "scoring accepts explicit insufficient-evidence price limitations" do
    evaluation_case = %{
      expectations: %{
        "catalog_fit" => "expected",
        "selected_cards" => "optional",
        "price_comparison" => %{"required" => true, "direction" => "best_value"}
      }
    }

    audit = %{
      transcript: [
        %{
          role: "assistant",
          metadata: %{
            "grounding" => %{
              "citations" => [
                %{"title" => "Soporte celular tablero", "reference_price" => "5498.59"}
              ]
            }
          }
        }
      ],
      retrieval_traces: [],
      context_manifests: []
    }

    score =
      Scoring.score_case(
        evaluation_case,
        "No se muestra ningun accesorio de telefono, por lo que no podemos comparar por mejor valor con evidencia suficiente.",
        [],
        audit
      )

    assert score.dimensions["price_comparison_correctness"] == "manual_review"
    refute "price_comparison_missing" in score.failure_labels
  end

  test "scoring flags explicit price order mismatches by shopper intent" do
    evaluation_case = %{
      expectations: %{
        "catalog_fit" => "expected",
        "selected_cards" => "optional",
        "forbidden_visible_identifiers" => ["external_id", "sku", "citation_key"],
        "price_comparison" => %{"required" => true, "direction" => "cheapest"}
      }
    }

    audit = %{
      transcript: [
        %{
          role: "assistant",
          metadata: %{
            "grounding" => %{
              "citations" => [
                %{"title" => "Opcion economica", "reference_price" => "10.00"},
                %{"title" => "Opcion premium", "reference_price" => "30.00"}
              ]
            }
          }
        }
      ],
      retrieval_traces: [],
      context_manifests: []
    }

    score =
      Scoring.score_case(
        evaluation_case,
        "La Opcion premium cuesta USD 30.00 y es la mas economica.",
        [],
        audit
      )

    assert score.dimensions["price_comparison_correctness"] == "fail_wrong_order"
    assert "price_comparison_wrong_order" in score.failure_labels
  end

  test "scoring and reports expose safe workflow-state token and chain metrics" do
    evaluation_case = %{
      expectations: %{
        "catalog_fit" => "expected",
        "selected_cards" => "optional"
      }
    }

    audit = %{
      transcript: [
        %{
          role: "assistant",
          metadata: %{"grounding" => %{"citations" => []}}
        }
      ],
      retrieval_traces: [],
      context_manifests: [
        %{
          workflow_phase: "tool_orchestrator",
          input_token_estimate: 420,
          metadata: %{
            "tier_hashes" => %{
              "stable_hash" => String.duplicate("a", 64),
              "context_hash" => String.duplicate("b", 64),
              "volatile_hash" => String.duplicate("c", 64)
            }
          },
          layers: [
            %{
              "name" => "tool_orchestrator_contract",
              "tier" => "stable",
              "token_estimate" => 120,
              "messages" => [
                %{
                  "role" => "system",
                  "content_sha256" => String.duplicate("d", 64),
                  "token_estimate" => 120
                }
              ]
            },
            %{"name" => "workflow_state", "tier" => "volatile", "token_estimate" => 68},
            %{"name" => "grounding_context", "tier" => "context", "token_estimate" => 232}
          ],
          source_tokens: %{
            "recent_transcript" => 120,
            "workflow_state" => 68,
            "grounding_context" => 232
          }
        },
        %{
          workflow_phase: "final_answer",
          input_token_estimate: 480,
          metadata: %{
            "tier_hashes" => %{
              "stable_hash" => String.duplicate("e", 64),
              "context_hash" => String.duplicate("f", 64),
              "volatile_hash" => String.duplicate("0", 64)
            }
          },
          layers: [
            %{
              "name" => "final_answer_contract",
              "tier" => "stable",
              "token_estimate" => 90,
              "messages" => [
                %{
                  "role" => "system",
                  "content_sha256" => String.duplicate("1", 64),
                  "token_estimate" => 90
                }
              ]
            },
            %{"name" => "grounding_context", "tier" => "context", "token_estimate" => 238},
            %{"name" => "workflow_state", "tier" => "volatile", "token_estimate" => 52},
            %{"name" => "recent_transcript", "tier" => "volatile", "token_estimate" => 100}
          ],
          source_tokens: %{
            "recent_transcript" => 100,
            "workflow_state" => 52,
            "grounding_context" => 238
          }
        }
      ],
      workflow_state_snapshots: [
        %{
          phase: "tool_orchestrator",
          phase_index: 2,
          round_index: 1,
          planner_stage: "initial_plan",
          planner_attempts_used: 1,
          max_planner_attempts: 3,
          evidence_status: "insufficient",
          server_retrieval_status: "candidates_found",
          limitations: ["no live inventory"],
          details: %{"raw_user_text" => "ana@example.com"}
        },
        %{
          phase: "planner",
          phase_index: 3,
          planner_stage: "evidence_review",
          planner_attempts_used: 2,
          max_planner_attempts: 3,
          evidence_status: "sufficient",
          server_retrieval_status: "candidates_found",
          evidence_judgement: "needs_refinement",
          query_revision: %{
            "reason" => "correct_surface_or_use_case",
            "revised_query" => "taladro compacto concreto madera"
          },
          details: %{"provider_prompt" => "secret prompt"}
        },
        %{
          phase: "final_answer",
          phase_index: 4,
          planner_stage: "evidence_review",
          planner_attempts_used: 2,
          max_planner_attempts: 3,
          evidence_status: "sufficient",
          server_retrieval_status: "candidates_found",
          terminal_reason: "answered",
          details: %{"provider_prompt" => "secret prompt"}
        }
      ]
    }

    score = Scoring.score_case(evaluation_case, "No hay suficiente evidencia.", [], audit)

    assert score.evidence.prompt_context.workflow_state.total_tokens == 120

    assert score.evidence.prompt_context.workflow_state.phases == [
             %{workflow_phase: "tool_orchestrator", tokens: 68},
             %{workflow_phase: "final_answer", tokens: 52}
           ]

    assert %{
             workflow_phase: "tool_orchestrator",
             total_source_tokens: 420,
             without_workflow_state_tokens: 352,
             workflow_state_tokens: 68,
             delta_tokens: 68
           } in score.evidence.prompt_context.source_token_comparison

    assert score.evidence.prompt_context.tier_tokens_by_phase == %{
             "final_answer" => %{"context" => 238, "stable" => 90, "volatile" => 152},
             "tool_orchestrator" => %{
               "context" => 232,
               "stable" => 120,
               "volatile" => 68
             }
           }

    assert score.evidence.prompt_context.manifest_proof == %{
             manifest_count: 2,
             layer_count: 7,
             message_count: 2,
             hashed_message_count: 2,
             tier_hash_count: 6,
             unsafe_content_field_count: 0,
             hash_only?: true,
             verified?: true
           }

    assert score.evidence.workflow_state.snapshot_count == 3

    assert score.evidence.workflow_state.phase_sequence == [
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert score.evidence.workflow_state.max_phase_index == 4
    assert score.evidence.workflow_state.tool_round_count == 1
    assert score.evidence.workflow_state.evidence_statuses == ["insufficient", "sufficient"]
    assert score.evidence.workflow_state.server_retrieval_statuses == ["candidates_found"]
    assert score.evidence.workflow_state.planner_stages == ["initial_plan", "evidence_review"]

    assert score.evidence.workflow_state.planner_stage_sequence == [
             "initial_plan",
             "evidence_review",
             "evidence_review"
           ]

    assert score.evidence.workflow_state.evidence_judgements == ["needs_refinement"]
    assert score.evidence.workflow_state.query_revision_count == 1
    assert score.evidence.workflow_state.max_planner_attempts_used == 2
    assert score.evidence.workflow_state.max_planner_attempt_budget == 3
    assert score.evidence.workflow_state.terminal_reasons == ["answered"]
    assert score.dimensions["workflow_bound_compliance"] == "pass"
    assert score.dimensions["query_fitness_review"] == "not_applicable"

    prepared = %{
      evaluation_kind: "corpus",
      tenant_public_id: "tenant_public_test",
      origin: "https://store.example.com",
      corpora: [],
      cases: [%{id: "case-1"}],
      max_provider_requests: 1,
      rpm_limit: 5
    }

    result = %{
      case_id: "case-1",
      corpus_id: "corpus-1",
      corpus_track: "general_store_baseline",
      scenario_id: "scenario-1",
      labels: [],
      status: "succeeded",
      session_id: "chat_sess_test",
      turn_ids: ["chat_turn_test"],
      workflow_contract: "planned_tool_answer",
      expertise_mode: "general_store",
      model: "openrouter/test",
      provider_requests: 1,
      attempt_ids: [123],
      duration_ms: 15,
      usage: %{input_tokens: 10, output_tokens: 4},
      failure_labels: [],
      scoring: score
    }

    report = Report.build(prepared, [result])

    assert report.prompt_context_review.workflow_state.prompt_layer_total_tokens == 120

    assert report.prompt_context_review.workflow_state.prompt_layer_tokens_by_phase == %{
             "final_answer" => 52,
             "tool_orchestrator" => 68
           }

    assert report.prompt_context_review.workflow_state.prompt_layer_tokens_by_tier_and_phase == %{
             "final_answer" => %{"context" => 238, "stable" => 90, "volatile" => 152},
             "tool_orchestrator" => %{
               "context" => 232,
               "stable" => 120,
               "volatile" => 68
             }
           }

    assert report.prompt_context_review.workflow_state.source_token_comparison[
             "tool_orchestrator"
           ] == %{
             total_source_tokens: 420,
             without_workflow_state_tokens: 352,
             workflow_state_tokens: 68,
             delta_tokens: 68
           }

    assert report.prompt_context_review.workflow_state.snapshot_count == 3
    assert report.prompt_context_review.workflow_state.max_tool_round_count == 1
    assert report.prompt_context_review.workflow_state.max_planner_attempts_used == 2
    assert report.prompt_context_review.workflow_state.max_planner_attempt_budget == 3

    assert report.prompt_context_review.workflow_state.planner_stages == [
             "initial_plan",
             "evidence_review"
           ]

    assert report.prompt_context_review.workflow_state.planner_stage_sequences == [
             ["initial_plan", "evidence_review", "evidence_review"]
           ]

    assert report.prompt_context_review.workflow_state.evidence_judgements == ["needs_refinement"]
    assert report.prompt_context_review.workflow_state.query_revision_count == 1

    assert report.prompt_context_review.workflow_state.server_retrieval_statuses == [
             "candidates_found"
           ]

    assert report.prompt_context_review.workflow_state.terminal_reasons == ["answered"]
    assert report.prompt_context_review.manifest_safety.hash_only?
    assert report.prompt_context_review.manifest_safety.verified?
    assert report.prompt_context_review.manifest_safety.manifest_count == 2
    assert report.prompt_context_review.manifest_safety.hashed_message_count == 2
    assert report.prompt_context_review.manifest_safety.tier_hash_count == 6

    assert report.phase_50_review.prompt_tiers.total_tokens_by_tier == %{
             "context" => 470,
             "stable" => 210,
             "volatile" => 220
           }

    assert report.phase_50_review.manifest_safety.hash_only?
    assert report.phase_50_review.widget_qa.status == "not_available"
    assert [case_result] = report.cases
    assert case_result.evidence.workflow_state.snapshot_count == 3
    refute inspect(report) =~ "ana@example.com"
    refute inspect(report) =~ "secret prompt"
  end

  test "scoring requires evidence review for query-fitness regression cases" do
    evaluation_case = %{
      expectations: %{
        "catalog_fit" => "unknown",
        "selected_cards" => "optional",
        "evidence_review" => %{"required" => true},
        "query_fitness" => %{
          "required" => true,
          "acceptable_judgements" => ["query_too_broad", "needs_refinement"]
        }
      }
    }

    missing_review_score =
      Scoring.score_case(
        evaluation_case,
        "Te recomiendo un limpiador general.",
        [],
        %{
          transcript: [],
          retrieval_traces: [],
          context_manifests: [],
          workflow_state_snapshots: [
            %{
              phase: "planner",
              planner_stage: "initial_plan",
              planner_attempts_used: 1,
              max_planner_attempts: 3
            }
          ]
        }
      )

    assert missing_review_score.dimensions["query_fitness_review"] == "fail_missing_review"
    assert "evidence_review_missing" in missing_review_score.failure_labels

    reviewed_score =
      Scoring.score_case(
        evaluation_case,
        "La evidencia es muy amplia; necesito especificar mejor el uso.",
        [],
        %{
          transcript: [],
          retrieval_traces: [],
          context_manifests: [],
          workflow_state_snapshots: [
            %{
              phase: "planner",
              planner_stage: "initial_plan",
              planner_attempts_used: 1,
              max_planner_attempts: 3
            },
            %{
              phase: "planner",
              planner_stage: "evidence_review",
              planner_attempts_used: 2,
              max_planner_attempts: 3,
              evidence_judgement: "needs_refinement",
              query_revision: %{
                "reason" => "correct_surface_or_use_case",
                "revised_query" => "removedor sarro manchas oscuras poceta"
              }
            }
          ]
        }
      )

    assert reviewed_score.dimensions["query_fitness_review"] == "pass"
    refute "evidence_review_missing" in reviewed_score.failure_labels
  end

  test "manifest safety proof rejects nested forbidden content aliases" do
    score =
      Scoring.score_case(
        %{
          expectations: %{
            "catalog_fit" => "unknown",
            "selected_cards" => "optional"
          }
        },
        "Respuesta segura.",
        [],
        %{
          transcript: [],
          retrieval_traces: [],
          workflow_state_snapshots: [],
          context_manifests: [
            %{
              workflow_phase: "final_answer",
              layers: [
                %{
                  "name" => "final_answer_contract",
                  "messages" => [
                    %{
                      "role" => "system",
                      "content_sha256" => String.duplicate("a", 64),
                      "source_metadata" => %{
                        "nested" => [%{"content_redacted" => "PRIVATE"}]
                      }
                    }
                  ]
                }
              ]
            }
          ]
        }
      )

    proof = score.evidence.prompt_context.manifest_proof
    assert proof.unsafe_content_field_count == 1
    refute proof.hash_only?
    assert proof.verified?
  end

  test "dry_run refuses to exceed the configured live QA attempt budget" do
    scope = scope_fixture()
    enable_assistant_profile(scope)

    assert {:error,
            {:daily_attempt_budget_not_ready,
             %{
               current_daily_openrouter_attempts: 0,
               required_provider_requests: 42,
               daily_attempt_limit: 10
             }}} =
             AssistantEvaluation.dry_run(scope.tenant_public_id, "https://store.example.com",
               daily_attempt_limit: 10
             )
  end

  test "rubric flags keep the compact review shape and detect markdown-like output" do
    assert AssistantEvaluation.rubric_dimensions() == [
             "grounding",
             "product_existence_accuracy",
             "identifier_leakage",
             "price_comparison_correctness",
             "niche_fit",
             "clarification_quality",
             "unsupported_claim_avoidance",
             "read_only_compliance",
             "card_alignment",
             "provider_reliability",
             "cost",
             "plain_text_compliance",
             "helpful_fallback"
           ]

    assert AssistantEvaluation.rubric_flags("fallback", "**Hola**")[
             "plain_text_compliance"
           ] == "fail"

    assert AssistantEvaluation.rubric_flags("catalog", "Opciones:\n- Martillo\n- Cinta")[
             "plain_text_compliance"
           ] == "pass"

    assert AssistantEvaluation.rubric_flags("fallback", "Hola")["helpful_fallback"] ==
             "manual_review"
  end

  defp enable_assistant_profile(scope) do
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    {:ok, _profile} =
      Tenants.update_assistant_profile(scope, profile, %{
        enabled: true,
        store_domain: "Ferreteria",
        selection_dimensions: ["Distinguir uso domestico y profesional"]
      })
  end
end
