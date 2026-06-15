defmodule AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.Operations.OpenRouterModelValidator
  alias AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker

  defmodule PassingValidator do
    def validate(_model, _opts) do
      {:ok,
       %{
         model_attrs: %{
           label: "Validated Test Model",
           capabilities: %{"tools" => true, "structured_outputs" => true},
           metadata: %{"validator" => "test"}
         },
         validation_run_attrs: %{
           step_summaries: %{"metadata" => %{"status" => "passed"}},
           metadata: %{"validator" => "test"}
         }
       }}
    end
  end

  defmodule FailingValidator do
    def validate(_model, _opts) do
      {:error,
       OpenRouterModelValidator.failure(
         "metadata_no_compatible_endpoints",
         "No compatible endpoints.",
         "metadata",
         %{},
         %{}
       )}
    end
  end

  test "enqueue/2 inserts a unique llm validation job" do
    {:ok, model} =
      OpenRouterCatalog.add_model("example/enqueued-model", enqueue_validation?: false)

    assert {:ok, job} = OpenRouterModelValidationWorker.enqueue(model)
    assert job.queue == "llm_validation"
    assert job.args["open_router_model_id"] == model.id
  end

  test "validate_model/2 marks a passing model validated and stores step summaries" do
    {:ok, model} = OpenRouterCatalog.add_model("example/worker-pass", enqueue_validation?: false)

    assert :ok =
             OpenRouterModelValidationWorker.validate_model(model.id, validator: PassingValidator)

    validated = OpenRouterCatalog.get_model!(model.id)
    assert validated.status == "validated"
    assert validated.validation_attempt_count == 1
    assert validated.validated_at

    run = OpenRouterCatalog.latest_validation_run(model.id)
    assert run.status == "validated"
    assert run.step_summaries["metadata"]["status"] == "passed"
    assert run.metadata["validator"] == "test"
  end

  test "validate_model/2 records failures and discards after the third attempt" do
    {:ok, model} = OpenRouterCatalog.add_model("example/worker-fail", enqueue_validation?: false)

    assert :ok =
             OpenRouterModelValidationWorker.validate_model(model.id, validator: FailingValidator)

    first_failed = OpenRouterCatalog.get_model!(model.id)
    assert first_failed.status == "validation_failed"
    assert first_failed.validation_attempt_count == 1

    assert :ok =
             OpenRouterModelValidationWorker.validate_model(first_failed.id,
               validator: FailingValidator
             )

    second_failed = OpenRouterCatalog.get_model!(model.id)
    assert second_failed.status == "validation_failed"
    assert second_failed.validation_attempt_count == 2

    assert :ok =
             OpenRouterModelValidationWorker.validate_model(second_failed.id,
               validator: FailingValidator
             )

    discarded = OpenRouterCatalog.get_model!(model.id)
    assert discarded.status == "discarded"
    assert discarded.enabled == false
    assert discarded.validation_attempt_count == 3

    run = OpenRouterCatalog.latest_validation_run(model.id)
    assert run.status == "discarded"
    assert run.safe_failure_code == "metadata_no_compatible_endpoints"
  end

  test "validate_model/2 only claims retryable catalog states" do
    {:ok, model} =
      OpenRouterCatalog.add_model("example/not-retryable", enqueue_validation?: false)

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)

    assert {:cancel, "OpenRouter model validation is not retryable"} =
             OpenRouterModelValidationWorker.validate_model(validated.id,
               validator: PassingValidator
             )
  end
end
