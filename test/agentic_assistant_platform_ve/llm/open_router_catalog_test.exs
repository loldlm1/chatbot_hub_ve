defmodule AgenticAssistantPlatformVe.LLM.OpenRouterCatalogTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModelValidationRun
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint

  @seeded_route_ids [
    "openrouter/openai/gpt-5.4-nano",
    "openrouter/openai/gpt-oss-120b",
    "openrouter/openai/gpt-oss-20b",
    "openrouter/deepseek/deepseek-v4-flash",
    "openrouter/minimax/minimax-m2.7",
    "openrouter/google/gemini-3.1-flash-lite",
    "openrouter/google/gemma-4-26b-a4b-it",
    "openrouter/google/gemma-4-31b-it"
  ]

  test "seeds current validated OpenRouter routes in default order" do
    assert OpenRouterCatalog.default_route_ids() == @seeded_route_ids
    assert OpenRouterCatalog.tenant_selectable_route_ids() == @seeded_route_ids
  end

  test "validated_route_ids returns enabled validated routes only" do
    {:ok, _pending} = OpenRouterCatalog.add_model("example/pending-model")
    {:ok, validated} = OpenRouterCatalog.add_model("example/validated-model")
    {:ok, disabled} = OpenRouterCatalog.add_model("example/disabled-model")
    {:ok, failed} = OpenRouterCatalog.add_model("example/failed-model")
    {:ok, discarded} = OpenRouterCatalog.add_model("example/discarded-model")

    {:ok, %{model: validated}} = OpenRouterCatalog.start_validation(validated)
    {:ok, %{model: _validated}} = OpenRouterCatalog.mark_validated(validated)
    {:ok, %{model: disabled}} = OpenRouterCatalog.start_validation(disabled)
    {:ok, %{model: disabled}} = OpenRouterCatalog.mark_validated(disabled)
    {:ok, _disabled} = OpenRouterCatalog.disable_model(disabled)
    {:ok, %{model: failed}} = OpenRouterCatalog.start_validation(failed)
    {:ok, _failed} = OpenRouterCatalog.mark_validation_failed(failed)
    {:ok, _discarded} = OpenRouterCatalog.discard_model(discarded)

    route_ids = OpenRouterCatalog.validated_route_ids()

    assert @seeded_route_ids -- route_ids == []
    assert "openrouter/example/validated-model" in route_ids
    refute "openrouter/example/pending-model" in route_ids
    refute "openrouter/example/disabled-model" in route_ids
    refute "openrouter/example/failed-model" in route_ids
    refute "openrouter/example/discarded-model" in route_ids
  end

  test "reorder_validated_models changes default route order without changing validation status" do
    [first, second | _rest] = OpenRouterCatalog.validated_models()

    assert {:ok, reordered} = OpenRouterCatalog.reorder_validated_models([second.id, first.id])

    assert Enum.map(Enum.take(reordered, 2), & &1.id) == [second.id, first.id]

    assert Enum.take(OpenRouterCatalog.default_route_ids(), 2) == [
             OpenRouterModel.route_id(second),
             OpenRouterModel.route_id(first)
           ]

    assert OpenRouterCatalog.get_model!(first.id).status == "validated"
    assert OpenRouterCatalog.get_model!(second.id).status == "validated"
  end

  test "reorder_validated_models rejects pending and disabled records" do
    {:ok, pending} =
      OpenRouterCatalog.add_model("example/not-orderable-pending", enqueue_validation?: false)

    {:ok, disabled} =
      OpenRouterCatalog.add_model("example/not-orderable-disabled", enqueue_validation?: false)

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(disabled)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)
    {:ok, disabled} = OpenRouterCatalog.disable_model(validated)

    assert {:error, :invalid_order} = OpenRouterCatalog.reorder_validated_models([pending.id])
    assert {:error, :invalid_order} = OpenRouterCatalog.reorder_validated_models([disabled.id])
  end

  test "add_model creates pending validation and duplicate adds do not reset history" do
    {:ok, model} =
      OpenRouterCatalog.add_model(" example/new-model ", %{
        label: "Example New Model",
        prompt_micros_per_million: 10,
        completion_micros_per_million: 20
      })

    assert model.model_id == "example/new-model"
    assert model.status == "pending_validation"
    assert model.enabled == true
    assert model.validation_attempt_count == 0
    assert OpenRouterModel.route_id(model) == "openrouter/example/new-model"

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    {:ok, %{model: failed}} = OpenRouterCatalog.mark_validation_failed(validating)

    assert failed.status == "validation_failed"
    assert failed.validation_attempt_count == 1

    assert {:ok, duplicate} = OpenRouterCatalog.add_model("example/new-model")
    assert duplicate.id == model.id
    assert duplicate.status == "validation_failed"
    assert duplicate.validation_attempt_count == 1
  end

  test "model changeset rejects provider-prefixed route ids" do
    changeset =
      OpenRouterModel.changeset(%OpenRouterModel{}, %{
        model_id: "openrouter/openai/gpt-oss-120b",
        status: "pending_validation",
        enabled: true,
        catalog_position: 1,
        validation_attempt_count: 0,
        currency: "USD",
        capabilities: %{},
        metadata: %{}
      })

    refute changeset.valid?

    assert "must be an OpenRouter model id without the openrouter/ route prefix" in errors_on(
             changeset
           ).model_id
  end

  test "provider endpoint changeset stores sanitized endpoint metadata" do
    {:ok, model} = OpenRouterCatalog.add_model("example/provider-endpoint-model")

    attrs = %{
      open_router_model_id: model.id,
      provider_slug: " DeepInfra ",
      provider_tag: "fast",
      provider_name: "DeepInfra",
      endpoint_id: "deepinfra/openai/gpt-oss-120b",
      status: "available",
      supported_parameters: ["tools", "response_format"],
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      context_length: 131_072,
      max_completion_tokens: 65_536,
      latency_p50_ms: 250,
      latency_p90_ms: 900,
      throughput_p50_tokens_per_second: Decimal.new("45.1250"),
      throughput_p90_tokens_per_second: Decimal.new("30.5000"),
      uptime_percent: Decimal.new("99.9500"),
      weighted_score: Decimal.new("88.1250"),
      eligible: true,
      eligibility_reason: "strict_capability_match",
      metadata_sha256: String.duplicate("a", 64),
      metadata_snapshot: %{"safe" => true}
    }

    assert {:ok, endpoint} =
             %OpenRouterProviderEndpoint{}
             |> OpenRouterProviderEndpoint.changeset(attrs)
             |> Repo.insert()

    assert endpoint.provider_slug == "deepinfra"
    assert endpoint.provider_name == "DeepInfra"
    assert endpoint.supported_parameters == ["tools", "response_format"]
    assert endpoint.eligible == true
    assert Decimal.equal?(endpoint.uptime_percent, Decimal.new("99.9500"))
    assert endpoint.metadata_snapshot == %{"safe" => true}
  end

  test "validation run changeset stores safe failure fields and optional chat session" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    {:ok, model} = OpenRouterCatalog.add_model("example/validation-run-model")
    started_at = DateTime.utc_now(:second)

    attrs = %{
      open_router_model_id: model.id,
      chat_session_id: session.id,
      attempt_number: 1,
      status: "validation_failed",
      step_summaries: %{"structured_output" => "failed"},
      safe_failure_code: "structured_output_contract",
      safe_failure_message: "Model returned invalid JSON for validation prompt.",
      metadata: %{"validator" => "offline"},
      started_at: started_at,
      completed_at: DateTime.add(started_at, 1, :second)
    }

    assert {:ok, run} =
             %OpenRouterModelValidationRun{}
             |> OpenRouterModelValidationRun.changeset(attrs)
             |> Repo.insert()

    assert run.chat_session_id == session.id
    assert run.safe_failure_code == "structured_output_contract"
    assert run.safe_failure_message == "Model returned invalid JSON for validation prompt."
    assert run.step_summaries == %{"structured_output" => "failed"}
  end

  test "validation state transitions retry until third failure then discard" do
    {:ok, model} = OpenRouterCatalog.add_model("example/retry-model")

    assert {:ok, %{model: first_validating, validation_run: first_run}} =
             OpenRouterCatalog.start_validation(model)

    assert first_validating.status == "validating"
    assert first_validating.validation_attempt_count == 1
    assert first_run.status == "validating"
    assert first_run.attempt_number == 1

    assert {:ok, %{model: first_failed, validation_run: failed_run}} =
             OpenRouterCatalog.mark_validation_failed(first_validating, %{
               safe_failure_code: "schema_contract",
               safe_failure_message: "Structured output was invalid.",
               step_summaries: %{"response_format" => "failed"}
             })

    assert first_failed.status == "validation_failed"
    assert first_failed.enabled == true
    assert failed_run.status == "validation_failed"
    assert failed_run.safe_failure_code == "schema_contract"

    assert {:ok, %{model: second_validating, validation_run: second_run}} =
             OpenRouterCatalog.retry_validation(first_failed)

    assert second_validating.validation_attempt_count == 2
    assert second_run.attempt_number == 2

    assert {:ok, %{model: second_failed}} =
             OpenRouterCatalog.mark_validation_failed(second_validating)

    assert second_failed.status == "validation_failed"

    assert {:ok, %{model: third_validating, validation_run: third_run}} =
             OpenRouterCatalog.retry_validation(second_failed)

    assert third_validating.validation_attempt_count == 3
    assert third_run.attempt_number == 3

    assert {:ok, %{model: discarded, validation_run: discarded_run}} =
             OpenRouterCatalog.mark_validation_failed(third_validating)

    assert discarded.status == "discarded"
    assert discarded.enabled == false
    assert discarded_run.status == "discarded"
    assert {:error, :not_retryable} = OpenRouterCatalog.retry_validation(discarded)
  end

  test "validated models can be disabled" do
    {:ok, model} = OpenRouterCatalog.add_model("example/disable-model")
    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)

    assert {:ok, %{model: validated, validation_run: run}} =
             OpenRouterCatalog.mark_validated(validating, %{
               capabilities: %{"tools" => true, "structured_outputs" => true},
               metadata: %{"source" => "test"}
             })

    assert validated.status == "validated"
    assert validated.enabled == true
    assert validated.validated_at
    assert validated.capabilities == %{"tools" => true, "structured_outputs" => true}
    assert run.status == "validated"

    assert {:ok, disabled} = OpenRouterCatalog.disable_model(validated)
    assert disabled.status == "disabled"
    assert disabled.enabled == false
    assert disabled.disabled_at
  end
end
