defmodule AgenticAssistantPlatformVeWeb.Admin.OpenRouterModelsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker

  test "redirects unauthenticated live access", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(conn, ~p"/admin/runtime/models")
  end

  test "lists validated models by default and filters non-validated states", %{conn: conn} do
    operator = operator_fixture()
    {:ok, pending} = OpenRouterCatalog.add_model("example/pending-ui", enqueue_validation?: false)
    validating = validating_model!("example/validating-ui")
    failed = failed_model!("example/failed-ui")
    discarded = discarded_model!("example/discarded-ui")
    disabled = disabled_model!("example/disabled-ui")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    assert html =~ "OpenRouter models"
    assert html =~ "openrouter/openai/gpt-oss-120b"
    refute html =~ pending.model_id
    refute html =~ failed.model_id

    for {status, model} <- [
          {"pending_validation", pending},
          {"validating", validating},
          {"validation_failed", failed},
          {"discarded", discarded},
          {"disabled", disabled}
        ] do
      {:ok, _view, html} =
        conn
        |> log_in_operator(operator)
        |> live(~p"/admin/runtime/models?status=#{status}")

      assert html =~ model.model_id
    end
  end

  test "does not render raw validation payloads", %{conn: conn} do
    operator = operator_fixture()

    failed_model!("example/safe-failure-ui",
      safe_failure_code: "metadata_no_compatible_endpoints",
      safe_failure_message: "No compatible endpoints.",
      step_summaries: %{
        "metadata" => %{"status" => "failed", "raw_payload" => "RAW_PROVIDER_BODY"}
      },
      metadata: %{"provider_response_body" => "RAW_PROVIDER_BODY"}
    )

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models?status=validation_failed")

    assert html =~ "No compatible endpoints."
    assert html =~ "metadata_no_compatible_endpoints"
    assert html =~ "Metadata: failed"
    refute html =~ "RAW_PROVIDER_BODY"
  end

  test "renders provider ranking explanations without raw endpoint snapshots", %{conn: conn} do
    operator = operator_fixture()
    model = validated_model!("example/provider-ranking-ui")

    provider_endpoint!(model, %{
      provider_slug: "deepinfra",
      provider_name: "DeepInfra",
      provider_tag: "fast",
      status: "available",
      supported_parameters: ["tools", "tool_choice", "response_format"],
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      latency_p90_ms: 900,
      throughput_p90_tokens_per_second: Decimal.new("30.5000"),
      weighted_score: Decimal.new("88.1250"),
      eligible: true,
      eligibility_reason: "strict_capability_match",
      metadata_snapshot: %{
        "score_explanation" => %{
          "components" => %{
            "input_price" => "0.21",
            "output_price" => "0.24",
            "latency_p90" => "0.72",
            "throughput_p90" => "0.84"
          },
          "raw_provider_body" => "RAW_PROVIDER_BODY"
        }
      }
    })

    provider_endpoint!(model, %{
      provider_slug: "missinghost",
      provider_name: "MissingHost",
      status: "available",
      supported_parameters: ["tools"],
      eligible: false,
      eligibility_reason: "missing_required_parameters:tool_choice",
      metadata_snapshot: %{"raw_provider_body" => "RAW_PROVIDER_BODY"}
    })

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    assert html =~ "Provider ranking"
    assert html =~ "1/2 eligible"
    assert html =~ "DeepInfra"
    assert html =~ "MissingHost"
    assert html =~ "88.1250"
    assert html =~ "Input price"
    assert html =~ "0.21"
    assert html =~ "Missing metrics"
    assert html =~ "missing_required_parameters:tool_choice"
    refute html =~ "RAW_PROVIDER_BODY"
  end

  test "owner adds a model and duplicate submit keeps one catalog row", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    html =
      render_submit(view, "create_model", %{
        "model" => %{"model_id" => " example/new-ui-model ", "label" => "New UI Model"}
      })

    assert html =~ "Model queued for validation."
    assert {:ok, model} = OpenRouterCatalog.fetch_model_by_model_id("example/new-ui-model")
    assert model.label == "New UI Model"
    assert model.status == "pending_validation"

    assert [
             %Oban.Job{
               worker: worker,
               args: %{"open_router_model_id" => model_id}
             }
           ] = Repo.all(Oban.Job)

    assert worker == inspect(OpenRouterModelValidationWorker)
    assert model_id == model.id

    html =
      render_submit(view, "create_model", %{
        "model" => %{"model_id" => "example/new-ui-model", "label" => "Ignored"}
      })

    assert html =~ "Model already exists with state pending validation."

    assert Repo.aggregate(
             from(model in OpenRouterModel, where: model.model_id == "example/new-ui-model"),
             :count,
             :id
           ) == 1

    assert Repo.aggregate(Oban.Job, :count, :id) == 1
  end

  test "create form rejects provider-prefixed route ids", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    html =
      render_submit(view, "create_model", %{
        "model" => %{"model_id" => "openrouter/example/bad-route", "label" => ""}
      })

    assert html =~ "must be an OpenRouter model id without the openrouter/ route prefix"
    assert {:error, :not_found} = OpenRouterCatalog.fetch_model_by_model_id("example/bad-route")
  end

  test "retry action is visible only for retryable failed models and enqueues validation", %{
    conn: conn
  } do
    operator = operator_fixture()

    failed =
      failed_model!("example/retry-ui",
        safe_failure_message: "Structured output was invalid.",
        step_summaries: %{"response_format" => %{"status" => "failed"}}
      )

    discarded = discarded_after_three_failures!("example/retry-hidden-ui")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models?status=validation_failed")

    assert html =~ failed.model_id
    assert html =~ "Retry"
    assert html =~ "Structured output was invalid."

    assert render_click(view, "retry_model", %{"id" => failed.id}) =~ "Validation retry enqueued."

    assert Enum.any?(Repo.all(Oban.Job), fn job ->
             job.worker == inspect(OpenRouterModelValidationWorker) and
               job.args["open_router_model_id"] == failed.id
           end)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models?status=discarded")

    assert html =~ discarded.model_id
    refute html =~ "Retry"
  end

  test "disable and discard actions hide models from tenant-selectable routing", %{conn: conn} do
    operator = operator_fixture()
    validated = validated_model!("example/disable-route-ui")
    failed = failed_model!("example/discard-route-ui")

    assert OpenRouterModel.route_id(validated) in OpenRouterCatalog.tenant_selectable_route_ids()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    assert render_click(view, "disable_model", %{"id" => validated.id}) =~
             "Model disabled for tenant routing."

    refute OpenRouterModel.route_id(validated) in OpenRouterCatalog.tenant_selectable_route_ids()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models?status=validation_failed")

    assert render_click(view, "discard_model", %{"id" => failed.id}) =~ "Model discarded."
    refute OpenRouterModel.route_id(failed) in OpenRouterCatalog.tenant_selectable_route_ids()
  end

  test "reorder controls persist global default order and write audit event", %{conn: conn} do
    operator = operator_fixture()
    [first, second | _rest] = OpenRouterCatalog.validated_models()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/runtime/models")

    assert html =~ "Global default route order"

    assert render_click(view, "move_model", %{"id" => first.id, "direction" => "down"}) =~
             "Global OpenRouter order updated."

    assert Enum.take(OpenRouterCatalog.default_route_ids(), 2) == [
             OpenRouterModel.route_id(second),
             OpenRouterModel.route_id(first)
           ]

    [event] = Audit.list_events(action: "admin.openrouter_model.reorder")
    assert event.target_id == Integer.to_string(first.id)
    assert event.metadata["direction"] == "down"
    assert event.metadata["route_count"] >= 2
  end

  test "tenant routing page does not show non-validated dynamic models", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Routing Hidden Store")

    {:ok, pending} =
      OpenRouterCatalog.add_model("example/not-tenant-selectable", enqueue_validation?: false)

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    refute html =~ pending.model_id
    refute html =~ OpenRouterModel.route_id(pending)
  end

  defp validating_model!(model_id) do
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)
    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    validating
  end

  defp failed_model!(model_id, attrs \\ []) do
    validating = validating_model!(model_id)
    {:ok, %{model: failed}} = OpenRouterCatalog.mark_validation_failed(validating, Map.new(attrs))
    failed
  end

  defp discarded_model!(model_id) do
    {:ok, model} = OpenRouterCatalog.add_model(model_id, enqueue_validation?: false)
    {:ok, discarded} = OpenRouterCatalog.discard_model(model)
    discarded
  end

  defp discarded_after_three_failures!(model_id) do
    first_failed = failed_model!(model_id)

    {:ok, %{model: second_validating}} = OpenRouterCatalog.retry_validation(first_failed)
    {:ok, %{model: second_failed}} = OpenRouterCatalog.mark_validation_failed(second_validating)
    {:ok, %{model: third_validating}} = OpenRouterCatalog.retry_validation(second_failed)
    {:ok, %{model: discarded}} = OpenRouterCatalog.mark_validation_failed(third_validating)

    discarded
  end

  defp validated_model!(model_id) do
    validating = validating_model!(model_id)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)
    validated
  end

  defp disabled_model!(model_id) do
    validated = validated_model!(model_id)
    {:ok, disabled} = OpenRouterCatalog.disable_model(validated)
    disabled
  end

  defp provider_endpoint!(model, attrs) do
    attrs =
      attrs
      |> Map.put(:open_router_model_id, model.id)
      |> Map.put_new(:supported_parameters, [])
      |> Map.put_new(:eligible, true)
      |> Map.put_new(:metadata_snapshot, %{})

    %OpenRouterProviderEndpoint{}
    |> OpenRouterProviderEndpoint.changeset(attrs)
    |> Repo.insert!()
  end
end
