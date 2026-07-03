defmodule AgenticAssistantPlatformVe.Operations.OpenRouterModelValidatorTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Operations.OpenRouterModelValidator

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "fails safely when OpenRouter does not list the model id", %{bypass: bypass} do
    expect_models(bypass, [])

    {:ok, model} =
      OpenRouterCatalog.add_model("example/missing-model", enqueue_validation?: false)

    assert {:error, failure} =
             OpenRouterModelValidator.validate(model, base_opts(bypass))

    assert failure.code == "metadata_model_not_found"
    assert failure.step_summaries["metadata"]["status"] == "failed"
    refute inspect(failure) =~ "sk-"
  end

  test "fails metadata gate when no endpoint supports hard parameters", %{bypass: bypass} do
    model_id = "example/no-compatible-endpoint"
    expect_models(bypass, [model_payload(model_id)])

    expect_endpoints(bypass, model_id, [
      %{
        "provider_name" => "Partial Provider",
        "supported_parameters" => ["tools", "response_format"]
      }
    ])

    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:error, failure} =
             OpenRouterModelValidator.validate(model, base_opts(bypass))

    assert failure.code == "metadata_no_compatible_endpoints"

    assert failure.step_summaries["metadata"]["failure_code"] ==
             "metadata_no_compatible_endpoints"

    assert OpenRouterCatalog.list_provider_endpoints(model.id) == []
  end

  test "syncs metadata, scores endpoints, and runs strict/tool gates", %{bypass: bypass} do
    model_id = "example/full-pass"
    expect_models(bypass, [model_payload(model_id)])
    expect_endpoints(bypass, model_id, endpoint_payloads())

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["validation_planner_stage"] == "initial_plan"
      assert Keyword.fetch!(opts, :skip_model_catalog_validation) == true
      assert Keyword.fetch!(opts, :structured_outputs) == true
      assert Keyword.fetch!(opts, :openrouter_response_healing) == true
      assert get_in(Keyword.fetch!(opts, :provider_policy), [:require_parameters]) == true

      {:ok,
       %Response{
         content: planner_json("answer_now"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["validation_planner_stage"] == "evidence_review"
      assert Keyword.fetch!(opts, :structured_outputs) == true

      {:ok,
       %Response{
         content: planner_json("final_answer", "evidence_review"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 9}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.fetch!(opts, :structured_outputs) == true

      {:ok,
       %Response{
         content: answer_json(),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 10}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.fetch!(opts, :tools_enabled) == true
      assert Keyword.fetch!(opts, :tool_choice) == "auto"

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4}),
         tool_calls: [%{"id" => "call_1", "type" => "function"}],
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    workflow_runner = fn _state, _opts ->
      {:ok, %{"chat_session_public_id" => "chat_sess_fake", "attempt_count" => 4}}
    end

    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:ok, result} =
             OpenRouterModelValidator.validate(
               model,
               Keyword.put(base_opts(bypass), :workflow_runner, workflow_runner)
             )

    summaries = result.validation_run_attrs.step_summaries
    assert summaries["metadata"]["status"] == "passed"
    assert summaries["strict_planner_schema"]["status"] == "passed"
    assert summaries["strict_evidence_review_schema"]["status"] == "passed"
    assert summaries["strict_evidence_review_schema"]["schema"] == "evidence_review"
    assert summaries["strict_final_answer_schema"]["status"] == "passed"
    assert summaries["native_tool"]["tool_call_count"] == 1

    endpoints = OpenRouterCatalog.list_provider_endpoints(model.id)
    assert Enum.map(endpoints, & &1.provider_slug) == ["deepinfra", "slowbox"]
    assert Enum.all?(endpoints, & &1.eligible)
    assert Enum.any?(endpoints, &Decimal.equal?(&1.weighted_score, Decimal.new("100.0000")))
  end

  test "constrains degraded weighted provider policy to compatible endpoints", %{bypass: bypass} do
    model_id = "example/degraded-weighted-policy"
    expect_models(bypass, [model_payload(model_id)])
    expect_endpoints(bypass, model_id, unscored_endpoint_payloads())

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, 4, fn request, opts ->
      policy = Keyword.fetch!(opts, :provider_policy)
      assert policy.degraded_from_profile == "weighted"
      assert policy.order == ["deepinfra", "slowbox"]
      assert policy.only == ["deepinfra", "slowbox"]

      response =
        case {request.metadata["workflow_phase"], request.metadata["validation_planner_stage"]} do
          {"planner", "initial_plan"} ->
            planner_json("answer_now")

          {"planner", "evidence_review"} ->
            planner_json("final_answer", "evidence_review")

          {"final_answer", _stage} ->
            answer_json()

          {"tool_orchestrator", _stage} ->
            ""
        end

      {:ok,
       %Response{
         content: response,
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8}),
         tool_calls: tool_calls_for_phase(request.metadata["workflow_phase"]),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    workflow_runner = fn _state, _opts ->
      {:ok, %{"chat_session_public_id" => "chat_sess_fake", "attempt_count" => 2}}
    end

    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:ok, result} =
             OpenRouterModelValidator.validate(
               model,
               Keyword.put(base_opts(bypass), :workflow_runner, workflow_runner)
             )

    metadata = result.validation_run_attrs.step_summaries["metadata"]
    assert metadata["degraded"] == true
    assert metadata["ranked_provider_count"] == 0
  end

  test "real workflow gate verifies candidate model, hard rules, and fallback absence", %{
    bypass: bypass
  } do
    with_validation_config(workflow_native_tool_orchestration: true)

    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    model_id = "example/workflow-pass"
    routed_model_id = model_id <> "-20260531"
    expect_models(bypass, [model_payload(model_id)])
    expect_endpoints(bypass, model_id, endpoint_payloads())

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == model_id
      assert Keyword.fetch!(opts, :skip_model_catalog_validation) == true

      {:ok,
       %Response{
         content: planner_json("tool_assessment"),
         provider: "openrouter",
         model: routed_model_id,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == model_id
      assert Keyword.fetch!(opts, :structured_outputs) == true
      assert Keyword.fetch!(opts, :native_tool_orchestration) == false

      {:ok,
       %Response{
         content: answer_json(),
         provider: "openrouter",
         model: routed_model_id,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    passthrough = fn _state, _phase, _opts -> {:ok, %{"status" => "passed"}} end
    native_runner = fn _state, _opts -> {:ok, %{"status" => "passed", "tool_call_count" => 1}} end
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:ok, result} =
             OpenRouterModelValidator.validate(
               model,
               base_opts(bypass)
               |> Keyword.put(:strict_schema_runner, passthrough)
               |> Keyword.put(:native_tool_runner, native_runner)
               |> Keyword.put(:validation_scope, scope)
               |> Keyword.put(:workflow_native_tool_orchestration, false)
               |> Keyword.put(:skip_budget, true)
             )

    workflow = result.validation_run_attrs.step_summaries["real_workflow"]
    assert workflow["status"] == "passed"
    assert workflow["workflow_phases"] == ["final_answer", "planner"]
    assert workflow["required_workflow_phases"] == ["planner", "final_answer"]
    assert workflow["native_tool_orchestration"] == false
    assert workflow["hidden_model_fallback_count"] == 0
    assert result.validation_run_attrs.chat_session_id
  end

  test "real workflow gate rejects a different response model", %{bypass: bypass} do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    model_id = "example/workflow-wrong-response-model"
    response_model = "example/other-model"
    expect_models(bypass, [model_payload(model_id)])
    expect_endpoints(bypass, model_id, endpoint_payloads())

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == model_id

      {:ok,
       %Response{
         content: planner_json("final_answer"),
         provider: "openrouter",
         model: response_model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == model_id

      {:ok,
       %Response{
         content: answer_json(),
         provider: "openrouter",
         model: response_model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10}),
         metadata: provider_metadata("DeepInfra")
       }}
    end)

    passthrough = fn _state, _phase, _opts -> {:ok, %{"status" => "passed"}} end
    native_runner = fn _state, _opts -> {:ok, %{"status" => "passed", "tool_call_count" => 1}} end
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:error, failure} =
             OpenRouterModelValidator.validate(
               model,
               base_opts(bypass)
               |> Keyword.put(:strict_schema_runner, passthrough)
               |> Keyword.put(:native_tool_runner, native_runner)
               |> Keyword.put(:validation_scope, scope)
               |> Keyword.put(:skip_budget, true)
             )

    assert failure.code == "workflow_gate_failed"
    assert failure.message == ":workflow_wrong_model"
    assert failure.metadata["failed_step"] == "real_workflow"
    assert failure.chat_session_id
  end

  test "real workflow gate stores wrapped workflow failures safely", %{bypass: bypass} do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    model_id = "example/workflow-safe-failure"
    expect_models(bypass, [model_payload(model_id)])
    expect_endpoints(bypass, model_id, endpoint_payloads())

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.model == model_id

      {:error,
       Error.invalid_response("Native tool loop requested too many rounds", %{
         "contract_failure" => "native_tool_loop_exhausted"
       })}
    end)

    passthrough = fn _state, _phase, _opts -> {:ok, %{"status" => "passed"}} end
    native_runner = fn _state, _opts -> {:ok, %{"status" => "passed", "tool_call_count" => 1}} end
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)

    assert {:error, failure} =
             OpenRouterModelValidator.validate(
               model,
               base_opts(bypass)
               |> Keyword.put(:strict_schema_runner, passthrough)
               |> Keyword.put(:native_tool_runner, native_runner)
               |> Keyword.put(:validation_scope, scope)
               |> Keyword.put(:skip_budget, true)
             )

    workflow = failure.step_summaries["real_workflow"]
    assert failure.code == "workflow_gate_failed"
    assert failure.message == "Native tool loop requested too many rounds"
    assert workflow["failure_category"] == "structured_contract_failure"
    assert workflow["contract_failure"] == "native_tool_loop_exhausted"
    assert failure.chat_session_id
    refute inspect(failure) =~ "%AgenticAssistantPlatformVe.Chat.Session"
  end

  defp base_opts(bypass) do
    [
      base_url: base_url(bypass),
      api_key: "sk-validator-test",
      provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
      provider_pacing: false
    ]
  end

  defp with_validation_config(overrides) do
    original =
      Application.get_env(:agentic_assistant_platform_ve, :openrouter_model_validation, [])

    Application.put_env(
      :agentic_assistant_platform_ve,
      :openrouter_model_validation,
      Keyword.merge(original, overrides)
    )

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :openrouter_model_validation, original)
    end)
  end

  defp model_payload(model_id) do
    %{
      "id" => model_id,
      "name" => "Example Validation Model",
      "pricing" => %{"prompt" => "0.0000001", "completion" => "0.0000001"},
      "context_length" => 131_072,
      "max_completion_tokens" => 8192,
      "supported_parameters" => [
        "reasoning",
        "tools",
        "tool_choice",
        "structured_outputs",
        "response_format"
      ]
    }
  end

  defp endpoint_payloads do
    [
      %{
        "provider_name" => "DeepInfra",
        "provider_slug" => "deepinfra",
        "status" => "available",
        "pricing" => %{"prompt" => "0.0000001", "completion" => "0.0000001"},
        "context_length" => 131_072,
        "supported_parameters" => [
          "reasoning",
          "tools",
          "tool_choice",
          "structured_outputs",
          "response_format"
        ],
        "latency" => %{"p90" => 0.5},
        "throughput" => %{"p90" => "30"}
      },
      %{
        "provider_name" => "SlowBox",
        "provider_slug" => "slowbox",
        "status" => "available",
        "pricing" => %{"prompt" => "0.0000002", "completion" => "0.0000002"},
        "context_length" => 131_072,
        "supported_parameters" => [
          "reasoning",
          "tools",
          "tool_choice",
          "structured_outputs",
          "response_format"
        ],
        "latency" => %{"p90" => 1.0},
        "throughput" => %{"p90" => "15"}
      }
    ]
  end

  defp unscored_endpoint_payloads do
    endpoint_payloads()
    |> Enum.map(&Map.drop(&1, ["latency", "throughput"]))
  end

  defp planner_json(turn_action, planner_stage \\ nil)

  defp planner_json("answer_now", planner_stage) do
    Jason.encode!(%{
      "turn_action" => "answer_now",
      "catalog_intent" => "none",
      "normalized_query" => "",
      "current_intent" => "",
      "follow_up_reference" => "",
      "context_layers_used" => [],
      "answer_text" => "Hola, puedo ayudar.",
      "tool_objective" => "",
      "evidence_gap" => "none",
      "planner_stage_echo" => planner_stage || "initial_plan",
      "tool_activity_text" => "",
      "evidence_judgement" => "not_applicable",
      "query_revision" => %{"reason" => "none", "revised_query" => ""},
      "evidence_fit_reason" => ""
    })
  end

  defp planner_json(turn_action, planner_stage)
       when turn_action in ["tool_assessment", "final_answer"] do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => "product_recommendation",
      "normalized_query" => "producto de validacion",
      "current_intent" => "producto de validacion",
      "follow_up_reference" => "",
      "context_layers_used" => [],
      "answer_text" => "",
      "tool_objective" =>
        if(turn_action == "tool_assessment", do: "producto de validacion", else: ""),
      "evidence_gap" => if(turn_action == "tool_assessment", do: "catalog_needed", else: "none"),
      "planner_stage_echo" => planner_stage || "initial_plan",
      "tool_activity_text" =>
        if(turn_action == "tool_assessment", do: "Buscando productos relacionados.", else: ""),
      "evidence_judgement" =>
        if(planner_stage == "evidence_review", do: "answer_ready", else: "not_applicable"),
      "query_revision" => %{"reason" => "none", "revised_query" => ""},
      "evidence_fit_reason" =>
        if(planner_stage == "evidence_review",
          do: "La evidencia coincide con la validacion.",
          else: ""
        )
    })
  end

  defp answer_json do
    Jason.encode!(%{
      "answer_text" => "Con la evidencia disponible puedo responder la validacion.",
      "card_mode" => "none",
      "selected_products" => []
    })
  end

  defp provider_metadata(provider_name) do
    %{
      "openrouter" => %{
        "providers" => [
          %{
            "provider_name" => provider_name,
            "endpoint_id" => String.downcase(provider_name) <> "/endpoint",
            "status" => 200
          }
        ]
      }
    }
  end

  defp tool_calls_for_phase("tool_orchestrator"),
    do: [%{"id" => "call_1", "type" => "function"}]

  defp tool_calls_for_phase(_phase), do: []

  defp expect_models(bypass, models) do
    Bypass.expect_once(bypass, "GET", "/models", fn conn ->
      json(conn, 200, %{"data" => models})
    end)
  end

  defp expect_endpoints(bypass, model_id, endpoints) do
    Bypass.expect_once(
      bypass,
      "GET",
      "/models/#{encoded_model_path(model_id)}/endpoints",
      fn conn ->
        json(conn, 200, %{"data" => %{"endpoints" => endpoints}})
      end
    )
  end

  defp encoded_model_path(model_id) do
    model_id
    |> String.split("/")
    |> Enum.map_join("/", fn segment -> URI.encode(segment, &URI.char_unreserved?/1) end)
  end

  defp base_url(bypass), do: "http://localhost:#{bypass.port}"

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
